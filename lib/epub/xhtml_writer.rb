# frozen_string_literal: true

require "cgi"
require "lib/epub/ir"

module EpubBuilder
  #
  # 中間表現の本文を、改ページごとの XHTML に書き出す
  #
  # - 改ページ（自動生成の改頁を含む）でファイルを分ける
  # - 1 行を 1 段落（<p>）にする。空行は <p><br /></p>
  # - 前書き・後書きは <div>、中見出しは <h2> にして目次に載せる
  # - 文字装飾は行をまたいでもよい。行末でいったん閉じ、次の行で開き直す
  #
  class XhtmlWriter
    Page = Struct.new(:id, :body, :headings, keyword_init: true)
    Heading = Struct.new(:id, :title, keyword_init: true)

    INLINE = {
      sesame: %(<em class="sesame">),
      tcy: %(<span class="tcy">),
      dakuten: %(<span class="dakuten">),
      bold: %(<span class="b">),
      italic: %(<span class="i">),
      strike: %(<span class="strike">),
    }.freeze
    INLINE_CLOSE = { sesame: "</em>" }.freeze
    LITERAL = { vbar: "｜", ldaq: "《", rdaq: "》", kome: "※" }.freeze
    PAGE_BREAKS = %i(page_break page_break_auto).freeze
    SAFE_URL = %r{\Ahttps?://}i

    attr_reader :warnings

    def initialize
      @warnings = []
    end

    def write(body)
      pages = []
      split_pages(body).each_with_index do |lines, index|
        @headings = []
        @page_id = format("p%04d", index + 1)
        @heading_count = 0
        @open_inline = []
        html = lines.map { |line| write_line(line) }.join("\n")
        pages << Page.new(id: @page_id, body: html, headings: @headings)
      end
      pages
    end

    private

    def split_pages(body)
      pages = [[]]
      body.each_line(chomp: true) do |line|
        if page_break_line?(line)
          pages << [] unless pages.last.empty?
        else
          pages.last << line
        end
      end
      # 改ページ直後と末尾の空行はページの余白になるだけなので捨てる
      pages.each do |lines|
        lines.shift while lines.first&.strip&.empty?
        lines.pop while lines.last&.strip&.empty?
      end
      pages.reject(&:empty?)
    end

    def page_break_line?(line)
      kinds = []
      rest = IR.replace_tokens(line) { |kind, _| kinds << kind; "" }
      rest.strip.empty? && !kinds.empty? && kinds.all? { |k| PAGE_BREAKS.include?(k) }
    end

    def write_line(line)
      block = nil
      indent = 0
      heading = false
      inner = +""
      reopen = @open_inline.map { |kind| INLINE.fetch(kind) }.join

      tokenize(line).each do |type, kind, arg|
        if type == :text
          inner << CGI.escapeHTML(kind)
          next
        end
        case kind
        when :introduction then block = %(<div class="introduction">)
        when :postscript then block = %(<div class="postscript">)
        when :introduction_end, :postscript_end then block = "</div>"
        when :indent then indent = IR.decode_int(arg)
        when :midashi, :big_midashi then heading = true
        when :midashi_end, :big_midashi_end then nil
        when :half_space then inner << %(<span class="half_em_space"></span>)
        when :zws then inner << "&#8203;"
        when :ruby
          base, rt = arg.split(IR::SEP, 2)
          inner << "<ruby>#{CGI.escapeHTML(base)}<rt>#{CGI.escapeHTML(rt.to_s)}</rt></ruby>"
        when :link
          if SAFE_URL.match?(arg)
            inner << %(<a href="#{CGI.escapeHTML(arg)}">)
            @open_inline << :link
          end
        when :link_end
          inner << "</a>" if @open_inline.delete(:link)
        when :illust
          inner << %(<img class="illust" src="#{CGI.escapeHTML(arg)}" alt="" />)
        when *LITERAL.keys then inner << LITERAL[kind]
        when *PAGE_BREAKS then nil
        else
          if INLINE.key?(kind)
            inner << INLINE[kind]
            @open_inline << kind
          elsif (opener = kind.to_s.delete_suffix("_end").to_sym) && INLINE.key?(opener)
            inner << (INLINE_CLOSE[opener] || "</span>") if @open_inline.delete(opener)
          else
            @warnings << "未対応の目印: #{kind}"
          end
        end
      end

      # 行をまたぐ装飾は行末で閉じる（次の行の先頭で開き直す）
      closing = @open_inline.reverse.map { |kind| kind == :link ? "</a>" : (INLINE_CLOSE[kind] || "</span>") }.join
      @open_inline.delete(:link)
      # 空行は装飾の途中でも空行として出す
      content = inner.empty? ? "" : reopen + inner + closing

      return block if block && content.empty? && !heading

      element =
        if heading
          @heading_count += 1
          id = "#{@page_id}h#{@heading_count}"
          @headings << Heading.new(id: id, title: strip_tags(content))
          %(<h2 id="#{id}" class="#{indent_class(indent)}">#{content}</h2>)
        elsif content.empty?
          "<p><br /></p>"
        else
          klass = indent.positive? ? %( class="#{indent_class(indent)}") : ""
          %(<p#{klass}>#{content}</p>)
        end
      block ? "#{block}\n#{element}" : element
    end

    def tokenize(line)
      result = []
      pos = 0
      line.to_enum(:scan, IR::TOKEN_PATTERN).each do
        m = Regexp.last_match
        result << [:text, line[pos...m.begin(0)]] if m.begin(0) > pos
        kind = IR::KIND_NAMES[m[1]] or raise ArgumentError, "unknown IR token"
        result << [:token, kind, m[2]]
        pos = m.end(0)
      end
      result << [:text, line[pos..]] if pos < line.length
      result
    end

    def indent_class(indent)
      "jisage_#{indent}"
    end

    def strip_tags(html)
      CGI.unescapeHTML(html.gsub(%r{<rt>.*?</rt>}, "").gsub(/<[^>]+>/, "")).delete("\u200B")
    end
  end
end

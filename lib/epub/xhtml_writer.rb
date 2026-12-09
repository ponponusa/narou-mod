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
  # - 挿絵は images（ImageStore）で EPUB に入れた画像を指す。大きい挿絵だけの行は 1 ページにする
  #
  class XhtmlWriter
    Page = Struct.new(:id, :body, :headings, :body_class, keyword_init: true)
    Split = Struct.new(:lines, :open_start, :open_end, :inline_start, :body_class, keyword_init: true)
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
    BLOCKS = %i(introduction postscript).freeze
    SAFE_URL = %r{\Ahttps?://}i

    attr_reader :warnings

    # images を渡さないときは、挿絵の引数をそのまま src にする（画像を入れない試作の確認用）
    def initialize(images: nil)
      @images = images
      @warnings = []
    end

    def write(body)
      pages = []
      split_pages(body).each_with_index do |(lines, body_class, inline_start), index|
        @headings = []
        @page_id = format("p%04d", index + 1)
        @heading_count = 0
        # 前のページから続く文字装飾は、ページの先頭で開き直す
        @open_inline = inline_start
        html = lines.map { |line| write_line(line) }.join("\n")
        pages << Page.new(id: @page_id, body: html, headings: @headings, body_class: body_class)
      end
      pages
    end

    private

    def split_pages(body)
      # 前書き・後書きと文字装飾は改ページをまたぎうるので、各ページの先頭と末尾で開いているものを持つ
      pages = [Split.new(lines: [], open_start: nil, inline_start: [])]
      open_block = nil
      open_inline = []
      body.each_line(chomp: true) do |line|
        if page_break_line?(line)
          next if pages.last.lines.empty?

          pages.last.open_end = open_block
          pages << Split.new(lines: [], open_start: open_block, inline_start: open_inline.dup)
        elsif single_page_illust?(line)
          # 単ページの挿絵は前書き・後書きの枠にも文字装飾にも入れない
          pages.last.open_end = open_block
          pages << Split.new(lines: [line], inline_start: [], body_class: "illust_page")
          pages << Split.new(lines: [], open_start: open_block, inline_start: open_inline.dup)
        else
          pages.last.lines << line
          open_block = block_after(line, open_block)
          open_inline = inline_after(line, open_inline)
        end
      end
      pages.last.open_end = open_block
      pages.filter_map do |page|
        lines = page.lines
        # 改ページ直後と末尾の空行はページの余白になるだけなので捨てる
        lines.shift while lines.first&.strip&.empty?
        lines.pop while lines.last&.strip&.empty?
        next if lines.empty?

        # 前書き・後書きの途中で分かれたページは、ページの中で閉じて次のページで開き直す
        lines.unshift(IR.tag(page.open_start)) if page.open_start
        lines.push(IR.tag(:"#{page.open_end}_end")) if page.open_end
        [lines, page.body_class, page.inline_start]
      end
    end

    # 行末で開いたままの文字装飾（write_line と同じく、リンクは行をまたがない）
    def inline_after(line, open_inline)
      open_inline = open_inline.dup
      IR.replace_tokens(line) do |kind, _|
        opener = kind.to_s.delete_suffix("_end").to_sym
        if INLINE.key?(kind)
          open_inline << kind
        elsif opener != kind && INLINE.key?(opener)
          open_inline.delete(opener)
        end
        ""
      end
      open_inline
    end

    # 挿絵の目印だけの行で、画像が単ページにする大きさのもの
    def single_page_illust?(line)
      return false unless @images

      tokens = tokenize(line)
      return false unless tokens.all? { |type, text| type == :token || text.strip.empty? }

      illusts = tokens.select { |type, kind| type == :token && kind == :illust }
      illusts.size == 1 && tokens.count { |type, _| type == :token } == 1 && @images.resolve(illusts[0][2])&.single_page
    end

    def block_after(line, open_block)
      IR.replace_tokens(line) do |kind, _|
        case kind
        when *BLOCKS then open_block = kind
        when :introduction_end, :postscript_end then open_block = nil
        end
        ""
      end
      open_block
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
        else write_inline(kind, arg, inner)
        end
      end

      # 行をまたぐ装飾は行末で閉じる（次の行の先頭で開き直す）
      closing = close_inline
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

    # 行の中に置ける目印を書き出す（ルビの親文字・ルビの中身にも使う）
    def write_inline(kind, arg, inner)
      case kind
      when :half_space then inner << %(<span class="half_em_space"></span>)
      when :zws then inner << "&#8203;"
      when :ruby
        base, rt = IR.ruby_parts(arg)
        inner << "<ruby>#{ruby_html(base)}<rt>#{ruby_html(rt)}</rt></ruby>"
      when :link
        if SAFE_URL.match?(arg)
          inner << %(<a href="#{CGI.escapeHTML(arg)}">)
          @open_inline << :link
        end
      when :link_end
        inner << "</a>" if @open_inline.delete(:link)
      when :illust
        if @images
          image = @images.resolve(arg)
          inner << %(<img class="illust" src="../#{CGI.escapeHTML(image.href)}" alt="" />) if image
        else
          inner << %(<img class="illust" src="#{CGI.escapeHTML(arg)}" alt="" />)
        end
      # 濁点つきの字は結合用の濁点（U+3099）を親の字の直後に付けて表す（暫定。濁点フォントは未対応）
      when :dakuten_end
        inner << "&#x3099;</span>" if @open_inline.delete(:dakuten)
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

    # ルビの親文字・ルビの中身。中で開いた装飾はその中で閉じる
    def ruby_html(text)
      outer = @open_inline
      @open_inline = []
      html = +""
      tokenize(text).each do |type, kind, arg|
        type == :text ? html << CGI.escapeHTML(kind) : write_inline(kind, arg, html)
      end
      html << close_inline
    ensure
      @open_inline = outer
    end

    def close_inline
      @open_inline.reverse.map { |kind| kind == :link ? "</a>" : (INLINE_CLOSE[kind] || "</span>") }.join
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

# frozen_string_literal: true

require "lib/novel/novelsetting"
require "lib/novel/downloader"
require "lib/novel/sitesetting"
require "lib/novel/novel_converter/title_decorator"
require "lib/novel/novel_converter/output_helper"
require "lib/output/inspector"
require "lib/conversion/html"
require "lib/conversion/illustration"
require "lib/epub/converter"
require "lib/epub/aozora"
require "lib/epub/plain_text"
require "lib/epub/text_source"

module EpubBuilder
  #
  # 管理小説（toc.yaml と 本文/*.yaml）を整形して中間表現の本文を作る
  #
  # NovelConverter の convert_main_for_novel と subtitles_to_sections_sequential の流れをなぞり、
  # template/novel.txt.erb の並びを目印で組み立てる。結果は TextSource と同じ形で、Builder にそのまま渡せる。
  #
  # 表紙は小説のフォルダの cover.jpg・cover.png・cover.jpeg（旧経路と同じ）。
  #
  # まだしないこと: 小説ごとの converter.rb（A8）、slice_size での分割、
  # 並列の経路と section キャッシュ（キャッシュは旧経路の青空形式なので、混ぜない）。
  # テンプレートの注記のうち目印がないもの（区切り線、柱、ページの左右中央、大きな文字、
  # 小さな文字、地付き、小書き）は出さない（A5）。
  #
  class NovelSource
    include NovelConverter::TitleDecorator

    ILLUST_LINE = /[ 　\t]*(#{IR::OPEN}#{IR::KINDS[:illust]}[^#{IR::CLOSE}]*#{IR::CLOSE})\n?/o

    def self.convert_novel(target)
      setting = NovelSetting.load(target)
      new(setting, data: Database.instance.get_data("id", setting.id) || {}).convert
    end

    def initialize(setting, data: {})
      @setting = setting
      @data = data
      @inspector = Inspector.new(setting)
      @illustration = Illustration.new(setting, @inspector)
      @converter = EpubConverter.new(setting, @inspector, @illustration)
      @unknown = []
    end

    def convert
      toc = Downloader.get_toc_data(@setting.archive_path)
      subtitles = cut_subtitles(toc["subtitles"] || [])
      @converter.subtitles = subtitles
      story = to_ir(@converter.convert(toc["story"].to_s, "story"))
      sections = convert_sections(subtitles, SiteSetting.find(toc["toc_url"]))

      title = @setting.novel_title.empty? ? toc["title"].to_s : @setting.novel_title
      author = @setting.novel_author.empty? ? toc["author"].to_s : @setting.novel_author
      TextSource::Result.new(
        title: label(decorate_title(title)), author: label(author),
        body: build_body(story, toc["toc_url"].to_s, sections),
        unknown_chuki: @unknown.uniq,
        use_dakuten_font: @converter.use_dakuten_font,
        setting: @setting,
        cover: NovelConverter::OutputHelper.get_cover_filename(@setting.archive_path),
        toc_url: toc["toc_url"].to_s
      )
    end

    private

    # NovelConverter#cut_subtitles と同じ（表示はしない）
    def cut_subtitles(subtitles)
      cut_size = @setting.cut_old_subtitles
      return subtitles if cut_size.zero?
      return subtitles[cut_size..] if cut_size < subtitles.size

      subtitles.last(1)
    end

    def convert_sections(subtitles, site_setting)
      html = HTML.new
      html.strip_decoration_tag = @setting.enable_strip_decoration_tag
      if site_setting
        html.set_illust_setting(current_url: site_setting["illust_current_url"],
                                grep_pattern: site_setting["illust_grep_pattern"])
      end
      section_dir = Downloader.get_novel_section_save_dir(@setting.archive_path)
      subtitles.each_with_index.map do |subinfo, i|
        @converter.current_index = i
        convert_section(load_section(subinfo, section_dir), html)
      end
    end

    def load_section(subinfo, section_dir)
      file_subtitle = subinfo["file_subtitle"] || subinfo["subtitle"]
      YAML.unsafe_load_file(section_dir.join("#{subinfo["index"]} #{file_subtitle}.yaml"))
    end

    # 1 話分。chapter・subtitle・前書き・本文・後書きを convert_multi でまとめて整形する
    def convert_section(section, html)
      element = section["element"].dup
      data_type = element.delete("data_type") || "text"
      @converter.data_type = data_type
      inputs = {}
      inputs[:chapter] = [section["chapter"].dup, "chapter"] if section["chapter"].to_s != ""
      @inspector.subtitle = section["subtitle"]
      inputs[:subtitle] = [section["subtitle"].to_s.dup, "subtitle"]
      element.each do |type, text|
        text = text.to_s
        if data_type != "text"
          html.string = text
          text = html.to_aozora(pre_html: data_type == "pre_html")
        end
        inputs[type] = [text.dup, type]
      end

      # 話ごとに濁点の有無を調べ、全体の有無に足し込む（旧経路と同じ）
      dakuten = @converter.use_dakuten_font
      @converter.use_dakuten_font = false
      converted = @converter.convert_multi(inputs).transform_values { |text| to_ir(text) }
      @converter.use_dakuten_font ||= dakuten

      {
        chapter: converted[:chapter].to_s,
        # 小見出しは整形を通らないので、ここで目印の文字を取り除く
        subchapter: to_ir(IR.sanitize(section["subchapter"].to_s.rstrip)),
        subtitle: converted[:subtitle].rstrip,
        introduction: converted["introduction"].to_s,
        body: converted["body"].to_s,
        postscript: converted["postscript"].to_s,
      }
    end

    def to_ir(text)
      IR.seal_ruby(Aozora.to_ir(text) { |chuki| @unknown << chuki })
    end

    # 表題・著者名は整形を通らない。目印の文字を取り除き、注記（二重山括弧など）を文字に直す
    def label(text)
      PlainText.label(Aozora.to_ir(IR.sanitize(text)))
    end

    # template/novel.txt.erb の並びを目印で組み立てる。表題ページは Builder が作る
    def build_body(story, toc_url, sections)
      lines = []
      lines.push("あらすじ：", story, "") unless story.empty?
      toc_url = IR.sanitize(toc_url)
      lines.push("掲載ページ:", "#{IR.tag(:link, toc_url)}#{toc_url}#{IR.tag(:link_end)}") unless toc_url.empty?
      sections.each { |section| lines.concat(section_lines(section)) }
      lines.join("\n")
    end

    def section_lines(section)
      lines = [IR.tag(:page_break)]
      unless section[:chapter].empty?
        lines.push("#{IR.indent(3)}#{IR.tag(:big_midashi)}#{section[:chapter]}#{IR.tag(:big_midashi_end)}",
                   IR.tag(:page_break))
      end
      lines.push("#{IR.indent(1)}#{section[:subchapter]}") unless section[:subchapter].empty?
      lines.push("", "#{IR.indent(@setting.enable_yokogaki ? 1 : 3)}" \
                     "#{IR.tag(:midashi)}#{section[:subtitle]}#{IR.tag(:midashi_end)}")
      lines.concat(comment_lines(section[:introduction], :introduction, before_separator: false))
      lines.push("", "", section[:body])
      lines.concat(comment_lines(section[:postscript], :postscript, before_separator: true))
      lines
    end

    # 前書き・後書き。挿絵は枠の外に出す（テンプレートの Helper.extract_illust_chuki と同じ）
    def comment_lines(text, kind, before_separator:)
      return [] if text.empty?

      illusts = []
      text = text.gsub(ILLUST_LINE) { illusts << Regexp.last_match(1); "" }
      lines =
        if @setting.author_comment_style == "plain"
          before_separator ? ["", text] : ["", "", text, ""]
        else
          # simple（字下げと小さな文字）も、今は前書き・後書きの枠で表す（A5）
          [IR.tag(kind), text, IR.tag(:"#{kind}_end")]
        end
      lines + illusts
    end
  end
end

# frozen_string_literal: true

require "cgi"
require "lib/core/narou"
require "lib/epub/ir"
require "lib/epub/text_source"
require "lib/epub/novel_source"
require "lib/epub/xhtml_writer"
require "lib/epub/package"
require "lib/epub/identifier"
require "lib/epub/image_store"
require "lib/epub/plain_text"

module EpubBuilder
  CSS_PATH = File.join(Narou.preset_dir, "epub", "vertical.css")

  #
  # 試作: テキストファイルまたは管理小説から縦書き EPUB を作る
  #
  # 戻り値は { epub:, text:, warnings: }。convert からは設定 convert.ebook-engine=builtin のときに使う。
  # subjects は dc:subject に書くタグ
  #
  class Builder
    def self.build_from_text_file(path, epub_path:, text_path: nil, subjects: [])
      new.build(TextSource.convert_file(path), epub_path: epub_path, text_path: text_path, subjects: subjects)
    end

    # target は小説の ID・URL・タイトルなど、NovelSetting.load が受け付けるもの
    def self.build_from_novel(target, epub_path:, text_path: nil, subjects: [])
      new.build(NovelSource.convert_novel(target), epub_path: epub_path, text_path: text_path, subjects: subjects)
    end

    def build(source, epub_path:, text_path: nil, subjects: [])
      # ID は作品ごとに固定する（変換のたびに変わると、端末が別の本として扱う）
      package = Package.new(title: source.title, author: source.author, subjects: subjects,
                            identifier: Identifier.for_source(source))
      images = ImageStore.new(package, source.setting.archive_path)
      writer = XhtmlWriter.new(images: images)
      pages = writer.write(source.body)
      package.add_css("style/book.css", File.read(CSS_PATH, encoding: "UTF-8"))
      css = ["style/book.css"]

      # 表紙の画像があれば、表紙のページを先頭に置く。表題ページは「表題」として目次に載せる
      cover_href = source.cover && images.add_cover(source.cover)
      if cover_href
        href = package.add_page("cover", title: source.title, css_hrefs: css, body_class: "cover_page",
                                         body: %(<p><img class="cover" src="../#{CGI.escapeHTML(cover_href)}" alt="表紙" /></p>))
        package.add_toc("表紙", href)
      end
      title_href = package.add_page("title", title: source.title, css_hrefs: css, body_class: "title_page",
                                             body: title_page(source))
      package.add_toc(cover_href ? "表題" : "表紙", title_href)
      pages.each do |page|
        href = package.add_page(page.id, title: source.title, body: page.body, css_hrefs: css, body_class: page.body_class)
        page.headings.each { |heading| package.add_toc(heading.title, "#{href}##{heading.id}") }
      end
      package.write(epub_path)
      File.write(text_path, PlainText.document(title: source.title, author: source.author, body: source.body)) if text_path

      warnings = source.unknown_chuki.map { |c| "未対応の注記: #{c}" } + writer.warnings + images.warnings
      { epub: epub_path, text: text_path, warnings: warnings }
    end

    private

    def title_page(source)
      <<~HTML.chomp
        <h1>#{CGI.escapeHTML(source.title)}</h1>
        <p class="author">#{CGI.escapeHTML(source.author)}</p>
      HTML
    end
  end
end

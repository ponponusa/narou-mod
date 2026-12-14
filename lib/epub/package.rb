# frozen_string_literal: true

require "cgi"
require "securerandom"
require "time"
require "zip"

module EpubBuilder
  #
  # EPUB 3 のパッケージ（ZIP）を書き出す
  #
  # mimetype を先頭・無圧縮で置き、container.xml、OPF、nav、toc.ncx、本文 XHTML、CSS、画像を格納する。
  #
  class Package
    Item = Struct.new(:id, :href, :media_type, :properties, :body, :in_spine, keyword_init: true)

    OEBPS = "OEBPS"
    XHTML_HEAD = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE html>
      <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="ja" lang="ja">
    XML

    attr_reader :items

    # subjects は dc:subject に書くタグ（旧経路の convert.add-dc-subject-to-epub と同じもの）
    def initialize(title:, author:, vertical: true, identifier: "urn:uuid:#{SecureRandom.uuid}", modified: Time.now.utc,
                   subjects: [])
      @title = title
      @author = author
      @subjects = subjects.map { |s| s.to_s.strip }.reject(&:empty?)
      @vertical = vertical
      @identifier = identifier
      @modified = modified
      @items = []
      @toc = []
    end

    def add_css(href, css)
      @items << Item.new(id: "css_#{@items.size}", href: href, media_type: "text/css", body: css, in_spine: false)
    end

    def add_image(href, media_type:, body:)
      item = Item.new(id: "img_#{@items.size}", href: href, media_type: media_type, body: body, in_spine: false)
      @items << item
      item
    end

    def add_page(id, title:, body:, css_hrefs:, body_class: nil)
      href = "text/#{id}.xhtml"
      @items << Item.new(id: id, href: href, media_type: "application/xhtml+xml",
                         body: xhtml(title, body, css_hrefs, body_class), in_spine: true)
      href
    end

    def add_toc(title, href)
      @toc << [title, href]
    end

    def write(path)
      File.delete(path) if File.exist?(path)
      # mimetype に extra field を付けてはいけない（EPUB 3.3 4.3.3）。rubyzip は既定で時刻を付けるので抑止する
      Zip::OutputStream.open(path, suppress_extra_fields: true) do |zos|
        zos.put_next_entry("mimetype", nil, nil, Zip::Entry::STORED)
        zos.write "application/epub+zip"
        put(zos, "META-INF/container.xml", container_xml)
        put(zos, "#{OEBPS}/content.opf", opf)
        put(zos, "#{OEBPS}/nav.xhtml", nav)
        put(zos, "#{OEBPS}/toc.ncx", ncx)
        @items.each { |item| put(zos, "#{OEBPS}/#{item.href}", item.body) }
      end
      path
    end

    private

    def put(zos, name, body)
      zos.put_next_entry(name)
      zos.write body
    end

    def h(str)
      CGI.escapeHTML(str.to_s)
    end

    def xhtml(title, body, css_hrefs, body_class)
      links = css_hrefs.map { |css| %(<link rel="stylesheet" type="text/css" href="../#{h(css)}" />) }.join("\n")
      klass = body_class ? %( class="#{h(body_class)}") : ""
      <<~XML
        #{XHTML_HEAD.chomp}
        <head>
        <meta charset="UTF-8" />
        <title>#{h(title)}</title>
        #{links}
        </head>
        <body#{klass}>
        #{body}
        </body>
        </html>
      XML
    end

    def container_xml
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="#{OEBPS}/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
      XML
    end

    def opf
      manifest = @items.map do |item|
        props = item.properties ? %( properties="#{item.properties}") : ""
        %(    <item id="#{item.id}" href="#{h(item.href)}" media-type="#{item.media_type}"#{props}/>)
      end
      spine = @items.select(&:in_spine).map { |item| %(    <itemref idref="#{item.id}"/>) }
      direction = @vertical ? "rtl" : "ltr"
      subjects = @subjects.map { |subject| "\n    <dc:subject>#{h(subject)}</dc:subject>" }.join
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" xml:lang="ja">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="bookid">#{h(@identifier)}</dc:identifier>
            <dc:title>#{h(@title)}</dc:title>
            <dc:creator>#{h(@author)}</dc:creator>
            <dc:language>ja</dc:language>#{subjects}
            <meta property="dcterms:modified">#{@modified.utc.strftime("%Y-%m-%dT%H:%M:%SZ")}</meta>
          </metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
        #{manifest.join("\n")}
          </manifest>
          <spine page-progression-direction="#{direction}" toc="ncx">
        #{spine.join("\n")}
          </spine>
        </package>
      XML
    end

    def nav
      list = @toc.map { |title, href| %(<li><a href="#{h(href)}">#{h(title)}</a></li>) }.join("\n")
      css = @items.find { |item| item.media_type == "text/css" }
      link = css ? %(<link rel="stylesheet" type="text/css" href="#{h(css.href)}" />) : ""
      <<~XML
        #{XHTML_HEAD.chomp}
        <head>
        <meta charset="UTF-8" />
        <title>目次</title>
        #{link}
        </head>
        <body>
        <nav epub:type="toc" id="toc">
        <h1>目次</h1>
        <ol>
        #{list}
        </ol>
        </nav>
        </body>
        </html>
      XML
    end

    def ncx
      points = @toc.each_with_index.map do |(title, href), i|
        <<~XML.chomp
          <navPoint id="np#{i + 1}" playOrder="#{i + 1}"><navLabel><text>#{h(title)}</text></navLabel><content src="#{h(href)}"/></navPoint>
        XML
      end
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <head><meta name="dtb:uid" content="#{h(@identifier)}"/></head>
          <docTitle><text>#{h(@title)}</text></docTitle>
          <navMap>
        #{points.join("\n")}
          </navMap>
        </ncx>
      XML
    end
  end
end

# frozen_string_literal: true

require "tmpdir"
require "zip"
require "lib/novel/novel_converter/ebook_builder"

RSpec.describe NovelConverter::EbookBuilder do
  describe ".add_dc_subject_to_epub" do
    let(:stream_io) { double("stream_io", puts: nil, error: nil) }

    let(:opf_body) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>テスト</dc:title>
          </metadata>
        </package>
      XML
    end

    around do |example|
      Dir.mktmpdir do |dir|
        @dir = dir
        example.run
      end
    end

    def container_xml(full_path)
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="#{full_path}" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
      XML
    end

    def build_epub(entries)
      path = File.join(@dir, "test.epub")
      Zip::OutputStream.open(path) do |zos|
        zos.put_next_entry("mimetype", nil, nil, Zip::Entry::STORED)
        zos.write "application/epub+zip"
        entries.each do |name, body|
          zos.put_next_entry(name)
          zos.write body
        end
      end
      path
    end

    def read_entry(path, name)
      Zip::File.open(path) { |zip| zip.read(name).force_encoding(Encoding::UTF_8) }
    end

    it "container.xml が指す package.opf に dc:subject を追加する" do
      epub = build_epub(
        "META-INF/container.xml" => container_xml("item/package.opf"),
        "item/package.opf" => opf_body
      )

      result = described_class.add_dc_subject_to_epub(epub, ["ファンタジー", "R&D"], stream_io: stream_io)

      expect(result).to eq :success
      opf = read_entry(epub, "item/package.opf")
      expect(opf).to include("<dc:subject>ファンタジー</dc:subject>")
      expect(opf).to include("<dc:subject>R&amp;D</dc:subject>")
      expect(opf.index("<dc:subject>")).to be < opf.index("</metadata>")
    end

    it "container.xml が指す standard.opf にも dc:subject を追加する" do
      epub = build_epub(
        "META-INF/container.xml" => container_xml("OPS/standard.opf"),
        "OPS/standard.opf" => opf_body
      )

      expect(described_class.add_dc_subject_to_epub(epub, ["タグ"], stream_io: stream_io)).to eq :success
      expect(read_entry(epub, "OPS/standard.opf")).to include("<dc:subject>タグ</dc:subject>")
    end

    it "container.xml が無ければ EPUB 内の .opf ファイルを使う" do
      epub = build_epub("item/package.opf" => opf_body)

      expect(described_class.add_dc_subject_to_epub(epub, ["タグ"], stream_io: stream_io)).to eq :success
      expect(read_entry(epub, "item/package.opf")).to include("<dc:subject>タグ</dc:subject>")
    end

    it "OPF ファイルが無ければ :error を返す" do
      epub = build_epub("META-INF/container.xml" => container_xml("item/package.opf"))

      expect(stream_io).to receive(:error).with(/OPFファイルが見つかりませんでした/)
      expect(described_class.add_dc_subject_to_epub(epub, ["タグ"], stream_io: stream_io)).to eq :error
    end
  end
end

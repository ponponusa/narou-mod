# frozen_string_literal: true

require_relative "../spec_helper"
require "tmpdir"
require "nokogiri"
require "lib/cli/commandline"
require "lib/epub/builder"
require "lib/epub/image_info"

#
# golden 20 ケースから EPUB を作り、構造を確かめる（EPUBCheck の代わりの最低限の検査）
#
describe EpubBuilder::Builder do
  test_text_dir = File.expand_path("../data/convert_test", __dir__)
  cases = Dir.glob(File.join(test_text_dir, "*", "test_*.txt")).sort
  # 目印に使う文字（区切りの非文字と、種類・字数の私用領域の文字）。golden の入力には外字がない
  pua = /[\u{E000}-\u{F8FF}\u{FDD0}-\u{FDEF}]/

  before :all do
    @pwd = Dir.pwd
    Dir.chdir(test_text_dir)
    Inventory.load("local_setting")["convert.filename-to-ncode"] = false
    @original_stdout2 = $stdout2
    $stdout2 = StringIO.new
    @out_dir = ENV["EPUB_PROTOTYPE_OUT"] || Dir.mktmpdir("narou-epub-spec")
  end

  after :all do
    $stdout2 = @original_stdout2
    Dir.chdir(@pwd)
    FileUtils.remove_entry(@out_dir) unless ENV["EPUB_PROTOTYPE_OUT"]
  end

  # ZIP のローカルファイルヘッダを生バイトで読む（先頭エントリだけ）
  def first_zip_entry(path)
    bytes = File.binread(path, 30 + 64)
    signature, _version, _flags, method, _time, _date, _crc, csize, _usize, name_len, extra_len =
      bytes.unpack("VvvvvvVVVvv")
    name = bytes[30, name_len]
    data = bytes[30 + name_len + extra_len, csize]
    { signature: signature, method: method, name: name, extra_len: extra_len, data: data }
  end

  # EPUB の構造を確かめる（mimetype が先頭で無圧縮、OPF の必須項目、manifest の実在と XML の妥当性）
  def expect_valid_epub(epub, pua)
    entry = first_zip_entry(epub)
    expect(entry[:signature]).to eq 0x04034b50
    expect(entry[:name]).to eq "mimetype"
    expect(entry[:method]).to eq 0 # 無圧縮
    expect(entry[:extra_len]).to eq 0
    expect(entry[:data]).to eq "application/epub+zip"

    Zip::File.open(epub) do |zip|
      container = Nokogiri::XML(zip.read("META-INF/container.xml"), &:strict)
      opf_path = container.at_xpath("//c:rootfile", "c" => "urn:oasis:names:tc:opendocument:xmlns:container")["full-path"]
      opf_body = zip.read(opf_path).force_encoding(Encoding::UTF_8)
      expect(opf_body).not_to match(pua)
      opf = Nokogiri::XML(opf_body, &:strict)
      ns = { "opf" => "http://www.idpf.org/2007/opf", "dc" => "http://purl.org/dc/elements/1.1/" }
      expect(opf.at_xpath("//dc:identifier", ns).text).not_to be_empty
      expect(opf.at_xpath("//dc:title", ns).text).not_to be_empty
      expect(opf.at_xpath("//dc:language", ns).text).to eq "ja"
      expect(opf.at_xpath("//opf:meta[@property='dcterms:modified']", ns).text).to match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/)
      expect(opf.at_xpath("//opf:spine", ns)["page-progression-direction"]).to eq "rtl"
      expect(opf.xpath("//opf:item[@properties='nav']", ns).size).to eq 1

      # manifest の全項目が実在し、XHTML は厳密な XML として読める
      opf_dir = File.dirname(opf_path)
      opf.xpath("//opf:item", ns).each do |item|
        body = zip.read(File.join(opf_dir, item["href"]))
        # 画像は中身の種類が manifest の media-type と合っていること
        if item["media-type"].start_with?("image/")
          expect(EpubBuilder::ImageInfo.read(body)&.media_type).to eq item["media-type"]
          next
        end

        body.force_encoding(Encoding::UTF_8)
        expect(body).to be_valid_encoding
        expect(body).not_to match(pua)
        Nokogiri::XML(body, &:strict) if item["media-type"].include?("xml")
      end
    end
  end

  cases.each do |path|
    name = File.join(File.basename(File.dirname(path)), File.basename(path))

    it "#{name} から構造の正しい EPUB を作れる" do
      base = File.basename(path, ".txt")
      epub = File.join(@out_dir, "#{base}.epub")
      text = File.join(@out_dir, "#{base}.txt")
      result = described_class.build_from_text_file(name, epub_path: epub, text_path: text)

      expect_valid_epub(epub, pua)
      expect(File.read(text, encoding: "UTF-8")).not_to match(pua)
      expect(result[:warnings]).to eq []
    end
  end

  it "管理小説から構造の正しい EPUB を作れる" do
    Dir.mktmpdir("narou-epub-novel") do |dir|
      # 表紙、行の中の挿絵、単ページの挿絵を入れる（EPUBCheck が画像も読む）
      first = EpubNovelFixture::SECTIONS[0]
      body = "#{first["element"]["body"]}\n小さい挿絵［＃挿絵（挿絵/small.png）入る］の行\n［＃挿絵（挿絵/big.png）入る］"
      sections = [first.merge("element" => first["element"].merge("body" => body)), *EpubNovelFixture::SECTIONS[1..]]
      EpubNovelFixture.write_png(File.join(dir, "cover.png"), 300, 400)
      EpubNovelFixture.write_png(File.join(dir, "挿絵", "small.png"), 120, 90)
      EpubNovelFixture.write_png(File.join(dir, "挿絵", "big.png"), 600, 800)
      setting = NovelSetting.create(EpubNovelFixture.write(dir, sections: sections), true, true)
      source = EpubBuilder::NovelSource.new(setting).convert
      epub = File.join(@out_dir, "managed_novel.epub")
      text = File.join(@out_dir, "managed_novel.txt")
      result = described_class.new.build(source, epub_path: epub, text_path: text)

      expect_valid_epub(epub, pua)
      Zip::File.open(epub) do |zip|
        expect(zip.read("OEBPS/nav.xhtml").force_encoding(Encoding::UTF_8))
          .to include("表紙", "表題", "第一章　はじまり", "第１話　出会い", "第２話　ＨＴＭＬ", "第二章", "第３話　終わり")
        opf = Nokogiri::XML(zip.read("OEBPS/content.opf"))
        ns = { "opf" => "http://www.idpf.org/2007/opf" }
        cover = opf.xpath("//opf:item[@properties='cover-image']", ns)
        expect(cover.size).to eq 1
        expect(zip.read("OEBPS/#{cover.first["href"]}")).to eq File.binread(File.join(dir, "cover.png"))
        expect(opf.xpath("//opf:item[starts-with(@media-type, 'image/')]", ns).size).to eq 3
        expect(opf.at_xpath("//opf:spine/opf:itemref", ns)["idref"]).to eq "cover"
        pages = zip.glob("OEBPS/text/p*.xhtml").map { |entry| entry.get_input_stream.read.force_encoding(Encoding::UTF_8) }
        expect(pages.count { |page| page.include?(%(<body class="illust_page">)) }).to eq 1
        expect(pages.join).to match(%r{<p>小さい挿絵<img class="illust" src="\.\./image/i\d{4}\.png" alt="" /></p>})
      end
      expect(File.read(text, encoding: "UTF-8")).not_to match(pua)
      expect(result[:warnings]).to eq []
    end
  end

  # dc:identifier と toc.ncx の dtb:uid を読む
  def identifiers(epub)
    Zip::File.open(epub) do |zip|
      opf = Nokogiri::XML(zip.read("OEBPS/content.opf"), &:strict)
      ncx = Nokogiri::XML(zip.read("OEBPS/toc.ncx"), &:strict)
      [opf.at_xpath("//dc:identifier", "dc" => "http://purl.org/dc/elements/1.1/").text,
       ncx.at_xpath("//n:meta[@name='dtb:uid']", "n" => "http://www.daisy.org/z3986/2005/ncx/")["content"]]
    end
  end

  it "管理小説は何度変換しても同じ ID（目次の URL から作る）になる" do
    Dir.mktmpdir("narou-epub-novel") do |dir|
      setting = NovelSetting.create(EpubNovelFixture.write(dir), true, true)
      ids = 2.times.map do |i|
        epub = File.join(@out_dir, "identifier_#{i}.epub")
        described_class.new.build(EpubBuilder::NovelSource.new(setting).convert, epub_path: epub)
        identifiers(epub)
      end
      expected = EpubBuilder::Identifier.from_url("https://ncode.syosetu.com/n0000zz/")
      expect(ids).to eq [[expected, expected], [expected, expected]]
    end
  end

  it "テキストファイルは何度変換しても同じ ID（タイトルと作者から作る）になる" do
    path = cases.first
    name = File.join(File.basename(File.dirname(path)), File.basename(path))
    ids = 2.times.map do |i|
      epub = File.join(@out_dir, "identifier_text_#{i}.epub")
      described_class.build_from_text_file(name, epub_path: epub)
      identifiers(epub)
    end
    expect(ids.uniq.size).to eq 1
    expect(ids.first.uniq.size).to eq 1
    expect(ids.first.first).to match(/\Aurn:uuid:\h{8}-\h{4}-3\h{3}-[89ab]\h{3}-\h{12}\z/)
  end

  it "タグを dc:subject として OPF に書く（空のタグは書かない）" do
    path = cases.first
    name = File.join(File.basename(File.dirname(path)), File.basename(path))
    epub = File.join(@out_dir, "subjects.epub")
    described_class.build_from_text_file(name, epub_path: epub, subjects: ["異世界", " ", "R15 & <残酷>"])

    expect_valid_epub(epub, pua)
    Zip::File.open(epub) do |zip|
      opf = Nokogiri::XML(zip.read("OEBPS/content.opf"), &:strict)
      subjects = opf.xpath("//dc:subject", "dc" => "http://purl.org/dc/elements/1.1/").map(&:text)
      expect(subjects).to eq ["異世界", "R15 & <残酷>"]
    end
  end
end

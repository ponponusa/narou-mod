# frozen_string_literal: true

require_relative "../spec_helper"
require "tmpdir"
require "nokogiri"
require "lib/cli/commandline"
require "lib/epub/builder"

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
        body = zip.read(File.join(opf_dir, item["href"])).force_encoding(Encoding::UTF_8)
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
      setting = NovelSetting.create(EpubNovelFixture.write(dir), true, true)
      source = EpubBuilder::NovelSource.new(setting).convert
      epub = File.join(@out_dir, "managed_novel.epub")
      text = File.join(@out_dir, "managed_novel.txt")
      result = described_class.new.build(source, epub_path: epub, text_path: text)

      expect_valid_epub(epub, pua)
      Zip::File.open(epub) do |zip|
        nav = zip.glob("**/nav.xhtml").first || zip.glob("**/*nav*").first
        expect(zip.read(nav.name).force_encoding(Encoding::UTF_8))
          .to include("第一章　はじまり", "第１話　出会い", "第２話　ＨＴＭＬ", "第二章", "第３話　終わり")
      end
      expect(File.read(text, encoding: "UTF-8")).not_to match(pua)
      expect(result[:warnings]).to eq []
    end
  end
end

# frozen_string_literal: true

require_relative "../spec_helper"
require "lib/cli/commandline"
require "lib/novel/novelsetting"
require "lib/novel/converterbase"
require "lib/output/inspector"
require "lib/conversion/html"
require "lib/conversion/illustration"
require "lib/epub/converter"
require "lib/epub/aozora"
require "lib/epub/xhtml_writer"
require "tmpdir"

#
# 旧経路の整形（ConverterBase）と、複製した変換ロジック（EpubConverter）の出力を、
# 目印を青空文庫形式に戻して突き合わせる差分テスト。
#
# 旧経路も新しいロジック＋Aozora.from_ir で作れるか（4.0.0 改修要項の D14）を確かめる。
# 管理小説の経路と同じく、話ごとに data_type を設定して convert_multi で
# chapter・subtitle・前書き・本文・後書きをまとめて変換する。
#
describe "旧経路と新しい変換ロジックの差分" do
  test_text_dir = File.expand_path("../data/convert_test", __dir__)
  cases = Dir.glob(File.join(test_text_dir, "*", "test_*.txt")).sort
  text_types = %w(story chapter subtitle introduction body postscript)

  before :all do
    @pwd = Dir.pwd
    Inventory.load("local_setting")["convert.filename-to-ncode"] = false
    @original_stdout2 = $stdout2
    $stdout2 = StringIO.new
  end

  after :all do
    $stdout2 = @original_stdout2
    Dir.chdir(@pwd)
  end

  # 新旧それぞれの変換器を同じ設定で作る。挿絵はダウンロードせず、保存済みとみなす
  def build_converters(archive_path)
    setting = NovelSetting.create(archive_path, true, true)
    setting.author = ""
    setting.title = "差分テスト"
    [ConverterBase, EpubConverter].map do |klass|
      inspector = Inspector.new(setting)
      illustration = Illustration.new(setting, inspector)
      allow(illustration).to receive(:download_image) do |url, basename = nil|
        File.join(archive_path, Illustration::ILLUST_DIR, File.basename(basename || url, ".*") + ".png")
      end
      klass.new(setting, inspector, illustration)
    end
  end

  def to_aozora(ir_text)
    EpubBuilder::Aozora.from_ir(EpubBuilder::IR.seal_ruby(EpubBuilder::Aozora.to_ir(ir_text)))
  end

  # 1 話分を、管理小説の経路（subtitles_to_sections_sequential）と同じ呼び方で変換する
  def convert_section(converter, section, data_type: "text")
    converter.data_type = data_type
    converter.use_dakuten_font = false
    inputs = {}
    # 変換器は入力を書き換えるので、新旧それぞれに複製を渡す
    inputs[:chapter] = [section[:chapter].dup, "chapter"] if section[:chapter]
    inputs[:subtitle] = [section[:subtitle].dup, "subtitle"]
    section[:element].each { |type, text| inputs[type] = [text.dup, type] }
    converter.convert_multi(inputs)
  end

  def expect_same_section(old_converter, new_converter, section, data_type: "text")
    old = convert_section(old_converter, section, data_type: data_type)
    new = convert_section(new_converter, section, data_type: data_type)
    expect(new.transform_values { |text| to_aozora(text) }).to eq old
    expect(new_converter.use_dakuten_font).to eq old_converter.use_dakuten_font
  end

  cases.each do |path|
    name = File.join(File.basename(File.dirname(path)), File.basename(path))

    it "#{name} の本文を text_type ごとに変換しても一致する" do
      Dir.chdir(test_text_dir)
      old_converter, new_converter = build_converters("#{File.dirname(path)}/")
      body = File.read(path).gsub("\r", "").split("\n", 3)[2].to_s
      text_types.each do |type|
        old = old_converter.convert(body.dup, type)
        new = new_converter.convert(body.dup, type)
        expect(to_aozora(new)).to eq(old), "text_type: #{type}"
      end
    end

    it "#{name} の本文を 1 話として convert_multi で変換しても一致する" do
      Dir.chdir(test_text_dir)
      old_converter, new_converter = build_converters("#{File.dirname(path)}/")
      body = File.read(path).gsub("\r", "").split("\n", 3)[2].to_s
      section = {
        chapter: "第一章　はじまり", subtitle: "第1話　１２３の謎",
        element: { "introduction" => "前書きです。\n\n今回は１０話です！？", "body" => body,
                   "postscript" => "後書きです。≪予告≫は※※次回。" },
      }
      expect_same_section(old_converter, new_converter, section)
    end
  end

  context "HTML 形式の話（html.rb で青空文庫形式にしてから整形する）" do
    let(:archive) { Dir.mktmpdir("narou-differential") }

    after { FileUtils.remove_entry(archive) }

    def html_section(html_body, pre_html: false)
      html = HTML.new
      html.set_illust_setting(current_url: "https://example.com/novel/1/",
                              grep_pattern: '<img src="(?<src>[^"]+)"[^>]*>')
      element = { "introduction" => "<b>前書き</b>の<i>太字</i>と<s>取消</s>", "body" => html_body,
                  "postscript" => "後書き<br>２行目" }
      element.transform_values! do |text|
        html.string = text
        html.to_aozora(pre_html: pre_html)
      end
      { chapter: "第二章", subtitle: "第2話　ＨＴＭＬ", element: element }
    end

    it "br・p・ruby・b・i・s・img・傍点のタグを含む本文でも一致する" do
      old_converter, new_converter = build_converters("#{archive}/")
      body = <<~HTML
        <p>「<ruby>漢字<rp>(</rp><rt>かんじ</rt><rp>)</rp></ruby>の<ruby>読<rt>よ</rt></ruby>み」</p>
        <p><b>太字</b>と<i>斜体</i>と<s>取消線</s>、<em class="emphasisDots">強調</em>です。</p>
        <p>２０２６年１２月９日、ＡＢＣ！？　《二重山括弧》と≪記号≫</p><br>
        <img src="images/illust1.jpg" alt="">
        <p>画像の後の文章。https://example.com/page を見てください。</p>
        <p>&lt;タグ風&gt; &amp; 実体参照</p>
      HTML
      expect_same_section(old_converter, new_converter, html_section(body.delete("\n")), data_type: "html")
    end

    it "pre_html（改行を br に頼らない HTML）でも一致する" do
      old_converter, new_converter = build_converters("#{archive}/")
      body = "<p>一行目の<ruby>本文<rt>ほんぶん</rt></ruby></p>\n<p>二行目、<b>強調</b>！？</p>\n\n\n\n<p>空行の後</p>"
      expect_same_section(old_converter, new_converter, html_section(body, pre_html: true), data_type: "pre_html")
    end
  end

  context "行頭が目印になる本文（字下げの判定）" do
    let(:archive) { Dir.mktmpdir("narou-differential") }

    after { FileUtils.remove_entry(archive) }

    it "行頭のルビ・リンク・注記で、字下げの有無が従来と一致する" do
      old_converter, new_converter = build_converters("#{archive}/")
      body = <<~TEXT
        ｜漢字《かんじ》で始まる行
        https://example.com/ で始まる行
        ［＃改ページ］
        普通の行
        　字下げ済みの行
        ※※で始まる行
        ≪記号≫で始まる行
      TEXT
      %w(body textfile).each do |type|
        input = type == "textfile" ? "題名\n作者\n\n#{body}" : body
        expect(to_aozora(new_converter.convert(input.dup, type))).to eq(old_converter.convert(input.dup, type)), type
      end
    end
  end

  context "私用領域（U+E000〜U+F8FF）の文字を含む本文" do
    let(:archive) { Dir.mktmpdir("narou-differential") }

    after { FileUtils.remove_entry(archive) }

    # 外字の例。U+E000〜E005 と U+F000 台は、以前は目印の区切りや字数に使っていた文字
    let(:body) do
      <<~TEXT
        外字\u{E0A0}を含む文章。
        \u{F8FF}で始まる行
        ｜外\u{E003}字《がい\u{E001}じ》と\u{E000}\u{E105}\u{E002}\u{E001}の並び
        第\u{F003}話の１２３
      TEXT
    end

    it "外字として使われた私用領域の文字も、従来どおり残る" do
      old_converter, new_converter = build_converters("#{archive}/")
      %w(body textfile).each do |type|
        input = type == "textfile" ? "題名\n作者\n\n#{body}" : body
        expect(to_aozora(new_converter.convert(input.dup, type))).to eq(old_converter.convert(input.dup, type)), type
      end
    end

    it "XHTML にも外字が残り、目印の区切りの文字は残らない" do
      _, new_converter = build_converters("#{archive}/")
      writer = EpubBuilder::XhtmlWriter.new
      ir = EpubBuilder::IR.seal_ruby(EpubBuilder::Aozora.to_ir(new_converter.convert("#{body}\u{FDD0}\u{FDEF}", "body")))
      html = writer.write(ir).map(&:body).join("\n")
      expect(html).to include("\u{E0A0}", "\u{F8FF}", "\u{F003}")
      expect(html).to include %(<ruby>外\u{E003}字<rt>がい\u{E001}じ</rt></ruby>)
      expect(html).not_to match EpubBuilder::IR::NONCHARACTER_PATTERN
      expect(writer.warnings).to eq []
    end
  end
end

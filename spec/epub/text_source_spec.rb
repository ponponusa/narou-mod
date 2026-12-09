# frozen_string_literal: true

require_relative "../spec_helper"
require "lib/cli/commandline"
require "lib/epub/text_source"
require "lib/epub/aozora"
require "lib/epub/xhtml_writer"
require "lib/epub/plain_text"
require "lib/novel/converterbase"
require "tmpdir"

#
# 複製した変換ロジック（EpubConverter）が、目印を除けば従来の変換と同じ整形をしていることを、
# 目印を青空文庫形式に戻して golden ファイル（correct_test_*.txt）と比べて確かめる
#
describe EpubBuilder::TextSource do
  test_text_dir = File.expand_path("../data/convert_test", __dir__)
  cases = Dir.glob(File.join(test_text_dir, "*", "test_*.txt")).sort

  before :all do
    @pwd = Dir.pwd
    Dir.chdir(test_text_dir)
    Inventory.load("local_setting")["convert.filename-to-ncode"] = false
    @original_stdout2 = $stdout2
    $stdout2 = StringIO.new
  end

  after :all do
    $stdout2 = @original_stdout2
    Dir.chdir(@pwd)
  end

  def load_file(path)
    File.read(path).gsub("\r", "").rstrip
  end

  cases.each do |path|
    name = File.join(File.basename(File.dirname(path)), File.basename(path))

    it "#{name} は目印を戻すと golden と一致する" do
      result = described_class.convert_file(name)
      aozora = [result.title, result.author, "", EpubBuilder::Aozora.from_ir(result.body)].join("\n")
      correct = load_file(File.join(File.dirname(name), "correct_#{File.basename(name)}"))
      expect(aozora.rstrip).to eq correct
    end
  end

  # golden にない組み合わせ: ルビの親文字・ルビの中に縦中横・濁点・米印・傍点が入る
  context "ルビの中に目印が入る本文" do
    let(:text) do
      <<~TEXT
      題名
      作者

      ｜なに！？《なに》ということだ
      ｜ＡＢ《えーびー！？》だ
      ｜が゛ぎ《がぎ》だ
      ｜※印《こめじるし》だ
      ｜［＃傍点］強調［＃傍点終わり］《きょうちょう》だ
      あ゛っと言った
      TEXT
    end

    around do |example|
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "setting.ini"), "enable_dakuten_font = true\n")
        @setting = NovelSetting.create("#{dir}/", true, true)
        @setting.author = ""
        @setting.title = "ルビ"
        example.run
      end
    end

    def original_output
      inspector = Inspector.new(@setting)
      ConverterBase.new(@setting, inspector, Illustration.new(@setting, inspector)).convert(text.dup, "textfile")
    end

    it "目印を戻すと従来の変換と一致し、XHTML と .txt に目印の文字が残らない" do
      result = described_class.new(@setting).convert(text.dup)
      expect([result.title, result.author, EpubBuilder::Aozora.from_ir(result.body)].join("\n").rstrip)
        .to eq original_output.rstrip

      writer = EpubBuilder::XhtmlWriter.new
      html = writer.write(result.body).map(&:body).join("\n")
      plain = EpubBuilder::PlainText.document(title: result.title, author: result.author, body: result.body)
      expect(html).not_to match EpubBuilder::IR::PUA_PATTERN
      expect(plain).not_to match EpubBuilder::IR::PUA_PATTERN
      expect(html + plain).not_to match EpubBuilder::IR::NONCHARACTER_PATTERN
      expect(writer.warnings).to eq []
      expect(html).to include %(<ruby>なに<span class="tcy">!?</span>　<rt>なに</rt></ruby>)
      expect(html).to include %(<ruby><em class="sesame">強調</em><rt>きょうちょう</rt></ruby>)
      expect(plain).to include "が゛ぎ（がぎ）だ"
      expect(plain).to include "あ゛っと言った"
    end
  end
end

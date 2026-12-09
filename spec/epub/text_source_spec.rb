# frozen_string_literal: true

require_relative "../spec_helper"
require "lib/cli/commandline"
require "lib/epub/text_source"
require "lib/epub/aozora"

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
end

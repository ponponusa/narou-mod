# frozen_string_literal: true

require "tmpdir"
require "lib/cli/command/convert"

#
# -o（出力ファイル名の指定）
#
RSpec.describe Command::Convert, "-o" do
  let(:output) do
    StringIO.new.tap do |io|
      def io.error(str) = puts("[ERROR] #{str}")
    end
  end
  let(:output_filenames) { [] }

  before do
    @original_stdout2 = $stdout2
    $stdout2 = output
    allow(Narou).to receive(:lock).and_yield
    allow(Narou).to receive(:get_ebook_file_paths).and_return([])
    allow(Downloader).to receive(:novel_exists?).and_return(true)
    allow(Downloader).to receive(:get_data_by_target).and_return({ "id" => 7 })
    allow(NovelSetting).to receive(:load).and_return({ "enable_yokogaki" => false })
    allow(NovelConverter).to receive(:convert) do |_target, options|
      output_filenames << options[:output_filename]
      nil
    end
  end

  after { $stdout2 = @original_stdout2 }

  def run(*argv)
    described_class.new.execute(argv)
  end

  it "1件なら指定した名前のまま渡す" do
    run("7", "-o", "名前.txt")
    expect(output_filenames).to eq ["名前.txt"]
  end

  it "複数なら小説ごとに連番を1つだけ付ける" do
    run("7", "22", "29", "-o", "名前.txt")
    expect(output_filenames).to eq ["名前 (1).txt", "名前 (2).txt", "名前 (3).txt"]
  end

  it "-o がなければ名前を渡さない" do
    run("7", "22")
    expect(output_filenames).to eq [nil, nil]
  end

  it "変換元のテキストファイルと同じ名前なら、変換せずに元のテキストを残す" do
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        source = "題名\n作者\n\n　本文。\n"
        File.write("元.txt", source)
        expect { run("元.txt", "-o", "元.txt") }.to raise_error(ArgumentError, /変換元のテキストファイルと同じ/)
        expect(File.read("元.txt", encoding: "UTF-8")).to eq source
      end
    end
  end

  it "連番を付けた名前がほかの変換元と同じなら、変換せずに元のテキストを残す" do
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        source = "題名\n作者\n\n　2件目の本文。\n"
        File.write("a.txt", "題名\n作者\n\n　1件目の本文。\n")
        File.write("名前 (1).txt", source)
        expect { run("a.txt", "名前 (1).txt", "-o", "名前.txt") }.to raise_error(ArgumentError, /変換元のテキストファイルと同じ/)
        expect(File.read("名前 (1).txt", encoding: "UTF-8")).to eq source
      end
    end
  end

  context "小説と同じフォルダのテキストファイルを一緒に変換するとき" do
    around { |example| Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } } }

    before do
      File.write("名前 (1).txt", "題名\n作者\n\n　本文。\n")
      allow(NovelConverter).to receive(:convert_file).and_return(nil)
    end

    it "小説の変換にも変換元のテキストファイルを伝える" do
      run("7", "名前 (1).txt", "-o", "名前.txt")
      expect(NovelConverter).to have_received(:convert).with(anything, hash_including(source_filenames: ["名前 (1).txt"]))
    end

    it "前回の出力を片付けるときに、変換元のテキストファイルを消さない" do
      allow(Narou).to receive(:get_ebook_file_paths).and_return([File.expand_path("名前 (1).txt")])
      run("7", "名前 (1).txt", "-o", "別名.txt")
      expect(File.exist?("名前 (1).txt")).to be true
    end
  end
end

# frozen_string_literal: true

require "tmpdir"
require "lib/cli/command/convert"
require "lib/epub/builder"

#
# convert.ebook-engine=builtin で内蔵の EPUB 生成を使うか、AozoraEpub3 に戻すかの振り分け
#
RSpec.describe Command::Convert do
  let(:command) { described_class.new }
  let(:options) { command.instance_variable_get(:@options) }
  let(:archive_dir) { Dir.mktmpdir("narou-convert-spec") }
  let(:txt_path) { File.join(archive_dir, "[作者] 題名.txt") }
  let(:output) do
    StringIO.new.tap do |io|
      def io.error(str) = puts("[ERROR] #{str}")
    end
  end

  before do
    @original_stdout2 = $stdout2
    $stdout2 = output
    command.instance_variable_set(:@converted_txt_path, txt_path)
    command.instance_variable_set(:@converted_txt_count, 1)
    command.instance_variable_set(:@novel_data, { "id" => 7, "tags" => %w(異世界 end) })
    allow(Downloader).to receive(:get_novel_data_dir_by_target).with(7).and_return(archive_dir)
    allow(Narou).to receive(:economy?).and_return(false)
    allow(NovelConverter).to receive(:convert_txt_to_ebook_file).and_return("aozoraepub3.epub")
    allow(EpubBuilder::Builder).to receive(:build_from_novel).and_return({ warnings: ["未対応の注記: 柱"] })
  end

  after do
    $stdout2 = @original_stdout2
    FileUtils.remove_entry(archive_dir)
  end

  def convert
    command.send(:convert_txt_to_ebook_file)
  end

  it "設定がなければ AozoraEpub3 で作る" do
    expect(convert).to eq "aozoraepub3.epub"
    expect(EpubBuilder::Builder).not_to have_received(:build_from_novel)
  end

  context "convert.ebook-engine=builtin のとき" do
    before { options["ebook-engine"] = "builtin" }

    it "管理小説は内蔵の生成で、テキストファイルの拡張子を差し替えたパスに作る" do
      expect(convert).to eq File.join(archive_dir, "[作者] 題名.epub")
      expect(EpubBuilder::Builder).to have_received(:build_from_novel)
        .with(7, epub_path: File.join(archive_dir, "[作者] 題名.epub"), subjects: [])
      expect(NovelConverter).not_to have_received(:convert_txt_to_ebook_file)
      expect(output.string).to include("未対応の注記: 柱", "EPUBファイルを出力しました")
    end

    it "dc:subject の設定があれば、除外タグを除いたタグを渡す" do
      options["add-dc-subject-to-epub"] = true
      options["dc-subject-exclude-tags"] = "404,end"
      convert
      expect(EpubBuilder::Builder).to have_received(:build_from_novel).with(7, hash_including(subjects: ["異世界"]))
    end

    it "Kobo 用は端末の拡張子で作る" do
      command.device = double("device", kobo?: true, kindle?: false, ebook_file_ext: ".kepub.epub")
      expect(convert).to eq File.join(archive_dir, "[作者] 題名.kepub.epub")
    end

    it "--no-epub なら EPUB を作らない" do
      options["no-epub"] = true
      convert
      expect(EpubBuilder::Builder).not_to have_received(:build_from_novel)
      expect(NovelConverter).to have_received(:convert_txt_to_ebook_file).with(txt_path, hash_including(no_epub: true))
    end

    {
      "テキストファイルの変換" => -> { command.instance_variable_set(:@novel_data, nil) },
      "横書きの設定" => -> { options["yokogaki"] = true },
      "Kindle用の変換" => -> { command.device = double("device", kobo?: false, kindle?: true) },
      "分割変換（slice_size）" => -> { command.instance_variable_set(:@converted_txt_count, 2) },
      "--ignore-force・--ignore-defaultの指定" => -> { options["ignore-force"] = true },
      "編集したconverter.rbの使用" => lambda {
        File.write(File.join(archive_dir, "converter.rb"), <<~RUBY)
          converter do
            def after(io, text_type)
              super
              io.string.gsub!("A", "B")
              io
            end
          end
        RUBY
      },
      "出力ファイル名の拡張子" => -> { command.instance_variable_set(:@converted_txt_path, File.join(archive_dir, "book.epub")) },
    }.each do |reason, arrange|
      it "#{reason}は AozoraEpub3 に戻す" do
        instance_exec(&arrange)
        expect(convert).to eq "aozoraepub3.epub"
        expect(EpubBuilder::Builder).not_to have_received(:build_from_novel)
        expect(output.string).to include("#{reason}のため、AozoraEpub3でEPUBを作ります")
      end
    end

    it "ダウンロード時に作られたままの converter.rb なら内蔵の生成を使う" do
      template = Narou.script_dir.join("template", "converter.rb.erb").read(encoding: "UTF-8")
      generated = template.lines.reject { |line| line.start_with?("<%") }.join
      generated = generated.sub("# サンプル１", "#サンプル１").gsub("\n", "\r\n")
      File.write(File.join(archive_dir, "converter.rb"), generated)
      expect(convert).to eq File.join(archive_dir, "[作者] 題名.epub")
      expect(EpubBuilder::Builder).to have_received(:build_from_novel)
    end

    it "テキストファイルの拡張子が .txt 以外でも、EPUB は別のパスに作る" do
      command.instance_variable_set(:@converted_txt_path, File.join(archive_dir, "book.TXT"))
      expect(convert).to eq File.join(archive_dir, "book.epub")
      expect(EpubBuilder::Builder).to have_received(:build_from_novel)
        .with(7, epub_path: File.join(archive_dir, "book.epub"), subjects: [])
    end

    it "内蔵の生成が失敗したら AozoraEpub3 で作り直す" do
      allow(EpubBuilder::Builder).to receive(:build_from_novel).and_raise(ArgumentError, "壊れた本文")
      expect(convert).to eq "aozoraepub3.epub"
      expect(output.string).to include("[ERROR] 内蔵の生成でEPUBを作れませんでした（ArgumentError: 壊れた本文）")
    end
  end
end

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

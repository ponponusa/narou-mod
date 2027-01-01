# frozen_string_literal: true

require "tmpdir"
require "lib/novel/novelconverter"

#
# 小説の変換で、変換元のテキストファイルを上書きしない
#
RSpec.describe NovelConverter, "#convert_main" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  let(:converter) do
    described_class.allocate.tap do |converter|
      converter.instance_variable_set(:@setting, double("setting", archive_path: @dir))
      converter.instance_variable_set(:@output_filename, "名前.txt")
      allow(converter).to receive_messages(
        display_header: nil, display_footer: nil, initialize_event: nil, update_latest_convert_novel: nil,
        inspect_novel: nil, cleanup: nil, convert_main_for_novel: %w(前半 後半)
      )
    end
  end

  def path(name) = File.join(@dir, name)

  it "分割した出力のどれかが変換元と同じなら、何も書き込まずにエラーにする" do
    File.write(path("名前_2.txt"), "元の本文")
    converter.source_filenames = [path("名前_2.txt")]

    expect { converter.convert_main }.to raise_error(ArgumentError, /変換元のテキストファイルと同じ/)
    expect(File.read(path("名前_2.txt"), encoding: "UTF-8")).to eq "元の本文"
    expect(File.exist?(path("名前.txt"))).to be false
  end

  it "変換元と重ならなければ、分割した数だけ出力する" do
    converter.source_filenames = []
    expect(converter.convert_main).to eq [path("名前.txt"), path("名前_2.txt")]
    expect(File.read(path("名前_2.txt"), encoding: "UTF-8")).to eq "後半"
  end
end

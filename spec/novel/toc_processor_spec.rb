# frozen_string_literal: true

require "tmpdir"
require "lib/novel/downloader"

#
# 目次を比べて、更新された話だけを選ぶ
#
RSpec.describe Downloader, "#update_body_check" do
  let(:subtitle) do
    { "index" => "1", "chapter" => "第一章", "subchapter" => "前編", "subtitle" => "第1話", "file_subtitle" => "第1話",
      "subdate" => "2026/06/21 07:00", "subupdate" => nil }
  end
  let(:downloader) { described_class.allocate }

  around do |example|
    Dir.mktmpdir do |dir|
      @dir = Pathname.new(dir)
      example.run
    end
  end

  before do
    section_dir = @dir.join(Downloader::SECTION_SAVE_DIR_NAME)
    section_dir.mkpath
    section_dir.join("1 第1話.yaml").write("")
    allow(Inventory).to receive(:load).and_return({})
    allow(downloader).to receive(:get_novel_data_dir).and_return(@dir)
  end

  def updated(old, latest)
    downloader.update_body_check([old], [latest]).map { |item| item["index"] }
  end

  it "小章名が変わった話を選ぶ" do
    expect(updated(subtitle, subtitle.merge("subchapter" => "後編"))).to eq ["1"]
  end

  it "変わっていない話は選ばない" do
    expect(updated(subtitle, subtitle.dup)).to eq []
  end

  it "小章を保存していない古い目次とは、小章名を比べない" do
    expect(updated(subtitle.except("subchapter"), subtitle)).to eq []
  end
end

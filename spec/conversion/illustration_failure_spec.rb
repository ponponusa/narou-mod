# frozen_string_literal: true

require "tmpdir"
require "lib/loading/extension"
require "lib/novel/novelconverter"

#
# 取得できなかった挿絵の数え方
#
RSpec.describe Illustration, "#failed_count" do
  let(:inspector) { double("inspector", info: nil, error: nil) }
  let(:enable_illust) { true }
  let(:setting) { double("setting", archive_path: "#{@dir}/", enable_illust: enable_illust) }
  let(:illustration) { described_class.new(setting, inspector) }

  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  def stub_response(content_type)
    allow(URI).to receive(:open).and_yield(double("fp", meta: { "content-type" => content_type }, read: "data"))
  end

  def scan
    illustration.scanner(+"［＃挿絵（https://example.com/a.jpg）入る］") { |chuki| chuki }
  end

  it "通信に失敗したら数える" do
    allow(URI).to receive(:open).and_raise(SocketError)
    expect { scan }.to change(illustration, :failed_count).by(1)
  end

  it "画像の代わりに HTML が返ったら、一時的なエラーページかもしれないので数える" do
    stub_response("text/html")
    expect { scan }.to change(illustration, :failed_count).by(1)
  end

  it "未対応の画像形式は、取り直しても同じなので数えない" do
    stub_response("image/webp")
    expect { scan }.not_to change(illustration, :failed_count)
  end

  it "ほかのスレッドで起きた失敗は数えない" do
    allow(URI).to receive(:open).and_raise(SocketError)
    Thread.new { scan }.join
    expect(illustration.failed_count).to eq 0
  end

  context "挿絵を無効にしているとき" do
    let(:enable_illust) { false }

    it "挿絵は結果に残らないので数えない" do
      allow(URI).to receive(:open).and_raise(SocketError)
      expect { scan }.not_to change(illustration, :failed_count)
    end
  end
end

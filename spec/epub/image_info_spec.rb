# frozen_string_literal: true

require_relative "../spec_helper"
require "lib/epub/image_info"
require "tmpdir"

describe EpubBuilder::ImageInfo do
  def jpeg(*segments)
    "\xFF\xD8".b + segments.join.b + "\xFF\xD9".b
  end

  def segment(marker, payload)
    [0xFF, marker].pack("CC") + [payload.bytesize + 2].pack("n") + payload.b
  end

  # SOF の中身: 精度、縦、横、成分数
  def sof(width, height)
    [8, height, width, 1].pack("CnnC") + "\x01\x11\x00".b
  end

  it "PNG の縦横を読む" do
    Dir.mktmpdir do |dir|
      path = EpubNovelFixture.write_png(File.join(dir, "a.png"), 40, 30)
      expect(described_class.read(File.binread(path)).to_h).to eq(media_type: "image/png", ext: "png", width: 40, height: 30)
    end
  end

  it "GIF の縦横を読む" do
    gif = "GIF89a".b + [320, 200].pack("vv") + "\x00\x00\x00".b
    expect(described_class.read(gif).to_h).to eq(media_type: "image/gif", ext: "gif", width: 320, height: 200)
  end

  it "JPEG は Exif の中の縮小画像ではなく、本体の SOF から縦横を読む" do
    exif = "Exif\x00\x00".b + segment(0xC0, sof(160, 120))
    bytes = jpeg(segment(0xE1, exif), segment(0xDB, "\x00" * 65), segment(0xC2, sof(1200, 1600)))
    expect(described_class.read(bytes).to_h).to eq(media_type: "image/jpeg", ext: "jpg", width: 1200, height: 1600)
  end

  it "拡張子ではなく中身で種類を決め、扱えないものや壊れたものは nil にする" do
    expect(described_class.read("BM".b + ("\x00" * 60).b)).to be_nil
    expect(described_class.read("\x89PNG\r\n\x1A\n".b)).to be_nil
    expect(described_class.read(jpeg(segment(0xDA, "\x00\x00")))).to be_nil
    expect(described_class.read("\xFF\xD8\xFF\xE1\x00".b)).to be_nil
    expect(described_class.read("GIF89a".b + [0, 10].pack("vv"))).to be_nil
    expect(described_class.read("")).to be_nil
  end
end

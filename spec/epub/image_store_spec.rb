# frozen_string_literal: true

require_relative "../spec_helper"
require "lib/epub/image_store"
require "lib/epub/package"
require "lib/epub/xhtml_writer"
require "tmpdir"

describe EpubBuilder::ImageStore do
  around do |example|
    Dir.mktmpdir("narou-epub-images") do |dir|
      @outside = File.join(dir, "outside")
      @root = File.join(dir, "novel")
      FileUtils.mkdir_p([@outside, @root])
      example.run
    end
  end

  let(:package) { EpubBuilder::Package.new(title: "題", author: "作者") }
  let(:store) { described_class.new(package, @root) }

  def png(relative, width = 100, height = 80)
    EpubNovelFixture.write_png(File.join(@root, relative), width, height)
  end

  def images
    package.items.select { |item| item.media_type.start_with?("image/") }
  end

  it "小説のフォルダの画像を一度だけ入れ、同じ画像は同じ href を返す" do
    png("挿絵/a.png")
    first = store.resolve("挿絵/a.png")
    expect(first.href).to eq "image/i0001.png"
    expect(store.resolve("挿絵/../挿絵/a.png")).to equal first
    expect(images.map(&:href)).to eq ["image/i0001.png"]
    expect(images.first.body).to eq File.binread(File.join(@root, "挿絵/a.png"))
    expect(store.warnings).to eq []
  end

  it "拡張子が違っても中身の種類で入れる" do
    FileUtils.cp(png("a.png"), File.join(@root, "b.jpg"))
    expect(store.resolve("b.jpg").href).to eq "image/i0001.png"
    expect(images.first.media_type).to eq "image/png"
  end

  it "AozoraEpub3 と同じ大きさで単ページにするかを決める" do
    expect(store.resolve(File.basename(png("small.png", 399, 600))).single_page).to be false
    expect(store.resolve(File.basename(png("tall.png", 400, 600))).single_page).to be true
    expect(store.resolve(File.basename(png("wide.png", 600, 100))).single_page).to be true
  end

  it "表紙には cover-image を付ける" do
    png("cover.png")
    expect(store.add_cover("cover.png")).to eq "image/i0001.png"
    expect(images.first.properties).to eq "cover-image"
  end

  context "入れられない画像" do
    before do
      EpubNovelFixture.write_png(File.join(@outside, "x.png"), 10, 10)
      File.binwrite(File.join(@root, "a.bmp"), "BM".b + ("\x00" * 60).b)
      File.symlink(File.join(@outside, "x.png"), File.join(@root, "link.png"))
    end

    [
      ["フォルダの外を指す相対パス", "../outside/x.png", "小説のフォルダの外"],
      ["絶対パス", :absolute, "小説のフォルダの外"],
      ["フォルダの外を指すシンボリックリンク", "link.png", "小説のフォルダの外"],
      ["URL", "https://example.com/a.png", "URL"],
      ["BMP", "a.bmp", "PNG・JPEG・GIF ではない"],
      ["ないファイル", "nothing.png", "見つかりません"],
    ].each do |label, arg, reason|
      it "#{label}は入れず、警告を 1 つ出す" do
        arg = File.join(@outside, "x.png") if arg == :absolute
        expect(store.resolve(arg)).to be_nil
        expect(store.resolve(arg)).to be_nil
        expect(images).to eq []
        expect(store.warnings.size).to eq 1
        expect(store.warnings.first).to include(reason, arg)
      end
    end

    it "表紙も同じ決まりで断る" do
      expect(store.add_cover("../outside/x.png")).to be_nil
      expect(images).to eq []
    end
  end

  describe "XhtmlWriter の挿絵" do
    let(:ir) { EpubBuilder::IR }

    it "小さい挿絵は行の中に、大きい挿絵だけの行は前書きの枠の外の 1 ページにする" do
      png("small.png")
      png("big.png", 600, 800)
      body = [
        "本文#{ir.tag(:illust, "small.png")}の行",
        ir.tag(:introduction), "前書き", "  #{ir.tag(:illust, "big.png")}", "前書きの続き", ir.tag(:introduction_end),
        ir.tag(:illust, "nothing.png"),
      ].join("\n")
      writer = EpubBuilder::XhtmlWriter.new(images: store)
      pages = writer.write(body)
      expect(pages.map(&:body_class)).to eq [nil, "illust_page", nil]
      # 単ページの判定でページを分けるときに先に引いた大きい画像が 1 番になる
      expect(pages[0].body).to include(%(<p>本文<img class="illust" src="../image/i0002.png" alt="" />の行</p>),
                                       %(<div class="introduction">\n<p>前書き</p>\n</div>))
      expect(pages[1].body).to eq %(<p>  <img class="illust" src="../image/i0001.png" alt="" /></p>)
      expect(pages[2].body).to start_with(%(<div class="introduction">\n<p>前書きの続き</p>))
      expect(pages[2].body).not_to include("<img")
      expect(store.warnings.size).to eq 1
    end

    it "単ページの挿絵をはさんでも、前後の文字装飾は続く" do
      png("big.png", 600, 800)
      body = "#{ir.tag(:bold)}前\n#{ir.tag(:illust, "big.png")}\n後#{ir.tag(:bold_end)}\n装飾なし"
      pages = EpubBuilder::XhtmlWriter.new(images: store).write(body)
      expect(pages.map(&:body)).to eq [
        %(<p><span class="b">前</span></p>),
        %(<p><img class="illust" src="../image/i0001.png" alt="" /></p>),
        %(<p><span class="b">後</span></p>\n<p>装飾なし</p>),
      ]
    end
  end
end

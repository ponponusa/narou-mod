# frozen_string_literal: true

require_relative "../spec_helper"
require "lib/cli/commandline"
require "lib/epub/novel_source"
require "lib/epub/xhtml_writer"
require "tmpdir"

#
# 管理小説（toc.yaml と 本文/*.yaml）から、新しい経路の中間表現の本文を組み立てる
#
describe EpubBuilder::NovelSource do
  before :all do
    Inventory.load("local_setting")["convert.filename-to-ncode"] = false
    @original_stdout2 = $stdout2
    $stdout2 = StringIO.new
  end

  after :all do
    $stdout2 = @original_stdout2
  end

  around do |example|
    Dir.mktmpdir("narou-epub-novel") do |dir|
      @dir = dir
      example.run
    end
  end

  # 挿絵はダウンロードせず、保存済みとみなす
  before do
    allow_any_instance_of(Illustration).to receive(:download_image) do |_, url, basename = nil|
      File.join(@dir, Illustration::ILLUST_DIR, File.basename(basename || url, ".*") + ".png")
    end
  end

  def convert(sections: EpubNovelFixture::SECTIONS, toc: {}, data: {}, **settings)
    setting = NovelSetting.create(EpubNovelFixture.write(@dir, sections: sections, toc: toc), true, true)
    settings.each { |name, value| setting[name.to_s] = value }
    described_class.new(setting, data: data).convert
  end

  def write(result)
    writer = EpubBuilder::XhtmlWriter.new
    pages = writer.write(result.body)
    expect(writer.warnings).to eq []
    pages
  end

  it "章・話の見出しを順に目次に載せ、あらすじと掲載ページを先頭に置く" do
    result = convert
    pages = write(result)
    expect(result.title).to eq "合成《ごうせい》の小説"
    expect(result.author).to eq "作者名"
    expect(result.unknown_chuki).to eq []
    expect(pages.flat_map(&:headings).map(&:title))
      .to eq ["第一章　はじまり", "第１話　出会い", "第２話　ＨＴＭＬ", "第二章", "第３話　終わり"]
    expect(pages.first.body).to include("あらすじ：", "あらすじの本文です。",
                                        %(<a href="https://ncode.syosetu.com/n0000zz/">))
    html = pages.map(&:body).join("\n")
    expect(html).to include(%(<div class="introduction">), %(<div class="postscript">),
                            "<ruby>漢字<rt>かんじ</rt></ruby>", "<ruby>読<rt>よ</rt></ruby>",
                            %(<em class="sesame">強調</em>), %(<span class="b">前書き</span>), "幕間")
    expect(html).not_to match(/［＃|\u{FDD0}/)
  end

  it "章の見出しは独立したページにし、話の見出しは縦書きで３字下げにする" do
    pages = write(convert)
    chapter = pages.find { |page| page.headings.map(&:title) == ["第一章　はじまり"] }
    expect(chapter.body).to eq %(<h2 id="#{chapter.id}h1" class="jisage_3">第一章　はじまり</h2>)
    expect(pages.map(&:body).join).to include(%(class="jisage_3">第１話　出会い</h2>))
  end

  it "横書きの設定では話の見出しを１字下げにする" do
    expect(write(convert(enable_yokogaki: true)).map(&:body).join).to include(%(class="jisage_1">第１話　出会い</h2>))
  end

  it "小説の設定の表題・著者名を優先し、表題の装飾を付ける" do
    data = { "sitename" => "小説家になろう", "novel_type" => 1, "tags" => ["end"], "general_lastup" => Time.now }
    result = convert(data: data, novel_title: "別の《題》", novel_author: "別の作者", enable_add_date_to_title: true,
                     title_date_format: "【$ns】", title_date_align: "left", enable_add_end_to_title: true)
    expect(result.title).to eq "【小説家になろう】別の《題》 (完結)"
    expect(result.author).to eq "別の作者"
  end

  it "濁点の有無は、一部の話にだけあっても全体で有効にする" do
    expect(convert(enable_dakuten_font: true).use_dakuten_font).to be true
    expect(convert(enable_dakuten_font: false).use_dakuten_font).to be false
  end

  it "cut_old_subtitles で古い話を落とす" do
    titles = write(convert(cut_old_subtitles: 2)).flat_map(&:headings).map(&:title)
    expect(titles).to eq ["第二章", "第３話　終わり"]
  end

  it "前書き・後書きを plain で出す設定では枠を付けない" do
    html = write(convert(author_comment_style: "plain")).map(&:body).join("\n")
    expect(html).to include("前書きです。", "後書きです。")
    expect(html).not_to include(%(<div class="introduction">), %(<div class="postscript">))
  end

  it "前書き・後書きの挿絵は枠の外に出す" do
    sections = [{
      "chapter" => "", "subchapter" => "", "subtitle" => "挿絵の話",
      "element" => { "data_type" => "html", "introduction" => %(前書き<br><img src="https://example.com/a.jpg">),
                     "body" => "本文", "postscript" => %(後書き<img src="https://example.com/b.jpg">) },
    }]
    body = convert(sections: sections).body
    illust = EpubBuilder::IR::KINDS[:illust]
    intro_end = body.index(EpubBuilder::IR.tag(:introduction_end))
    post_end = body.index(EpubBuilder::IR.tag(:postscript_end))
    illusts = body.enum_for(:scan, /#{EpubBuilder::IR::OPEN}#{illust}/o).map { Regexp.last_match.begin(0) }
    expect(illusts.size).to eq 2
    expect(illusts[0]).to be > intro_end
    expect(illusts[1]).to be > post_end
  end

  it "整形を通らない表題・小見出し・目次の URL からも目印の文字を取り除く" do
    sections = [EpubNovelFixture::SECTIONS[0].merge("subchapter" => "小\u{FDD0}見出し\u{E0A0}")]
    result = convert(sections: sections, toc: { "title" => "題\u{FDD1}名", "toc_url" => "https://ncode.syosetu.com/n0000zz/\u{FDD2}" })
    html = write(result).map(&:body).join("\n")
    expect(result.title).to eq "題名"
    expect(html).to include("小見出し\u{E0A0}", %(<a href="https://ncode.syosetu.com/n0000zz/">))
    expect(html + result.title).not_to match EpubBuilder::IR::NONCHARACTER_PATTERN
  end
end

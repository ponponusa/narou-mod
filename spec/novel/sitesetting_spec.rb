# frozen_string_literal: true

require "lib/novel/sitesetting"

RSpec.describe SiteSetting do
  CURRENT_EPISODE_LIST_HTML = <<~HTML
    <li class="episode-list__chapter">
      <div class="episode-list__chapter-title">第一章</div>
    </li>
    <li class="episode-list__item">
      <a href="./12.html" class="episode-list__link">
        <span class="episode-list__mark"></span>
        <span class="episode-list__title" >第十二話</span>
        <time class="episode-list__date" itemprop="datePublished" datetime="2026-07-23T23:09Z">2026/07/23 23:09</time>
        <span class="episode-list__revision" title="2026/07/24 09:43改稿">(<u>改</u>)</span>
      </a>
    </li>
  HTML

  describe "ハーメルンR18設定" do
    subject(:setting) do
      described_class.load_file(
        File.expand_path("../../webnovel/h.syosetu.org.yaml", __dir__)
      )
    end

    it "matches h.syosetu.org URLs and keeps the R18 domain for downloads" do
      expect(setting.multi_match_once("https://h.syosetu.org/novel/420341/", "url")).to be_truthy
      expect(setting["toc_url"]).to eq("https://h.syosetu.org/novel/420341/")
      expect(setting["novel_info_url"]).to eq(
        "https://h.syosetu.org/?mode=ss_detail&nid=420341"
      )
      expect(setting["confirm_over18"]).to be(true)
      expect(setting["cookie"]).to eq("over18=off")
      expect(setting["sitename"]).to eq("ハーメルン")
    end

    it "does not match the all-ages domain" do
      expect(setting.multi_match_once("https://syosetu.org/novel/420959/", "url")).to be_nil
    end
  end

  %w(syosetu.org.yaml h.syosetu.org.yaml).each do |filename|
    describe "#{filename} の現行目次構造" do
      subject(:setting) do
        described_class.load_file(
          File.expand_path("../../webnovel/#{filename}", __dir__)
        )
      end

      it "extracts chapter, episode, and revision metadata" do
        expect(setting.multi_match_once(CURRENT_EPISODE_LIST_HTML, "subtitles")).to be_truthy
        expect(setting["chapter"]).to eq("第一章")
        expect(setting["index"]).to eq("12")
        expect(setting["href"]).to eq("12.html")
        expect(setting["subtitle"]).to eq("第十二話")
        expect(setting["subdate"]).to eq("2026/07/23 23:09")
        expect(setting["subupdate"]).to eq("2026/07/24 09:43")
      end

      it "accepts a non-empty mark and an omitted revision span" do
        html = CURRENT_EPISODE_LIST_HTML
               .sub(
                 '<span class="episode-list__mark"></span>',
                 '<span class="episode-list__mark">NEW</span>'
               )
               .sub(%r{\s*<span class="episode-list__revision".*?</span>}m, "")

        expect(setting.multi_match_once(html, "subtitles")).to be_truthy
        expect(setting["index"]).to eq("12")
        expect(setting["subtitle"]).to eq("第十二話")
        expect(setting["subupdate"]).to be_blank
      end

      # 奇数行のリンクには episode-list__link--shaded が追加で付く (#159)
      it "collects every row of a striped list without swallowing rows into the chapter" do
        row = lambda do |index, shaded|
          link_class = shaded ? "episode-list__link episode-list__link--shaded" : "episode-list__link"
          <<~ROW
            <li class="episode-list__item">
              <a href="./#{index}.html" class="#{link_class}">
                <span class="episode-list__mark"></span>
                <span class="episode-list__title" >第#{index}話</span>
                <time class="episode-list__date">2026/06/2#{index} 07:00</time>
              </a>
            </li>
          ROW
        end
        chapter = ->(name) { %(<li class="episode-list__chapter">\n<div class="episode-list__chapter-title">#{name}</div>\n</li>\n) }
        html = chapter["第一章"] + row[1, true] + row[2, false] + row[3, true] + chapter["第二章"] + row[4, false] + row[5, true]

        downloader = Downloader.allocate
        downloader.instance_variable_set(:@setting, setting)
        subtitles = downloader.get_subtitles(html, nil)

        expect(subtitles.map { |subtitle| subtitle.values_at("index", "chapter") }).to eq(
          [["1", "第一章"], ["2", ""], ["3", ""], ["4", "第二章"], ["5", ""]]
        )
      end

      it "accepts additional classes on every element of every row" do
        row = lambda do |index|
          <<~ROW
            <li class="episode-list__item episode-list__item--a">
              <a href="./#{index}.html" class="episode-list__link episode-list__link--a">
                <span class="episode-list__mark episode-list__mark--a"></span>
                <span class="episode-list__title episode-list__title--a" >第#{index}話</span>
                <time class="episode-list__date episode-list__date--a">2026/06/2#{index} 07:00</time>
                <span class="episode-list__revision episode-list__revision--a" title="2026/07/0#{index} 08:00改稿">(改)</span>
              </a>
            </li>
          ROW
        end
        html = <<~HTML + row[1] + row[2]
          <li class="episode-list__chapter episode-list__chapter--a">
            <div class="episode-list__chapter-title episode-list__chapter-title--a">第一章</div>
          </li>
        HTML
        downloader = Downloader.allocate
        downloader.instance_variable_set(:@setting, setting)

        expect(downloader.get_subtitles(html, nil).map { |subtitle| subtitle.values_at("index", "chapter", "subtitle", "subdate", "subupdate") }).to eq(
          [["1", "第一章", "第1話", "2026/06/21 07:00", "2026/07/01 08:00"],
           ["2", "", "第2話", "2026/06/22 07:00", "2026/07/02 08:00"]]
        )
      end

      it "removes ruby tags from chapter titles as it does from subtitles" do
        ruby = "<ruby>草原<rp>(</rp><rt>そうげん</rt><rp>)</rp></ruby>"
        html = <<~HTML
          <li class="episode-list__chapter"><div class="episode-list__chapter-title">#{ruby}編</div></li>
          <li class="episode-list__item"><a href="./1.html" class="episode-list__link">
          <span class="episode-list__mark"></span><span class="episode-list__title" >#{ruby}の朝</span>
          <time class="episode-list__date">2026/06/21 07:00</time></a></li>
        HTML
        downloader = Downloader.allocate
        downloader.instance_variable_set(:@setting, setting)

        expect(downloader.get_subtitles(html, nil).first.values_at("chapter", "subtitle")).to eq(["草原(そうげん)編", "草原(そうげん)の朝"])
      end
    end
  end
end

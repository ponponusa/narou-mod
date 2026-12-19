# frozen_string_literal: true

require_relative "../spec_helper"
require "lib/epub/identifier"
require "lib/epub/text_source"

#
# EPUB の dc:identifier を作品ごとに固定する
#
describe EpubBuilder::Identifier do
  describe ".from_url" do
    it "目次の URL から UUID v5（URL 名前空間）を作る" do
      # 期待値は Python の uuid.uuid5(uuid.NAMESPACE_URL, "https://ncode.syosetu.com/n2360ho") と同じ
      expect(described_class.from_url("https://ncode.syosetu.com/n2360ho/"))
        .to eq "urn:uuid:f5190c26-1d9a-50df-833a-24f93e37caaf"
      expect(described_class.from_url("https://kakuyomu.jp/works/16816700426044212766"))
        .to eq "urn:uuid:5aea4d14-829b-524e-ae21-d0b58329df04"
    end

    it "http と https、末尾のスラッシュの違いでは変わらない" do
      expected = described_class.from_url("https://ncode.syosetu.com/n2360ho")
      expect(described_class.from_url("http://ncode.syosetu.com/n2360ho/")).to eq expected
      expect(described_class.from_url("HTTPS://ncode.syosetu.com/n2360ho//")).to eq expected
    end

    it "作品が違えば違う ID になる" do
      expect(described_class.from_url("https://ncode.syosetu.com/n2360ho/"))
        .not_to eq described_class.from_url("https://ncode.syosetu.com/n0404jh/")
    end
  end

  describe ".from_title_author" do
    it "AozoraEpub3 と同じ ID を作る（Java の UUID.nameUUIDFromBytes と同じ）" do
      # 期待値は jshell で UUID.nameUUIDFromBytes("題名-作者".getBytes(UTF_8)) を実行した結果
      expect(described_class.from_title_author("題名", "作者"))
        .to eq "urn:uuid:9b434ed4-f5cd-3bb6-ac15-8b15efd10021"
    end
  end

  describe ".for_source" do
    def source(title: "題名", author: "作者", toc_url: nil)
      EpubBuilder::TextSource::Result.new(title: title, author: author, body: "", toc_url: toc_url)
    end

    it "目次の URL があれば URL から作り、タイトルが変わっても変わらない" do
      url = "https://ncode.syosetu.com/n0000zz/"
      expect(described_class.for_source(source(toc_url: url))).to eq described_class.from_url(url)
      expect(described_class.for_source(source(title: "【完結】題名", toc_url: url)))
        .to eq described_class.for_source(source(toc_url: url))
    end

    it "目次の URL がなければタイトルと作者から作る" do
      expect(described_class.for_source(source)).to eq described_class.from_title_author("題名", "作者")
      expect(described_class.for_source(source(toc_url: " "))).to eq described_class.from_title_author("題名", "作者")
    end
  end
end

# frozen_string_literal: true

require "yaml"
require "fileutils"
require "zlib"

#
# 新しい EPUB 経路の spec 用に、管理小説（toc.yaml と 本文/*.yaml）を合成して書き出す。
# 本文はすべて合成した文章で、ダウンロードした小説は使わない。
#
module EpubNovelFixture
  SECTIONS = [
    {
      "chapter" => "第一章　はじまり", "subchapter" => "", "subtitle" => "第1話　出会い",
      "element" => {
        "data_type" => "text",
        "introduction" => "前書きです。今回は１０話です！？",
        "body" => "　｜漢字《かんじ》の本文。\n「台詞です」\n\n　あ゛っと言った。",
        "postscript" => "後書きです。",
      },
    },
    {
      "chapter" => "", "subchapter" => "幕間", "subtitle" => "第2話　ＨＴＭＬ",
      "element" => {
        "data_type" => "html",
        "introduction" => "<b>前書き</b>の行<br>２行目",
        "body" => "「<ruby>読<rt>よ</rt></ruby>み」の<em class=\"emphasisDots\">強調</em>です。<br><br>次の段落。",
        "postscript" => "",
      },
    },
    {
      "chapter" => "第二章", "subchapter" => "", "subtitle" => "第3話　終わり",
      "element" => { "data_type" => "text", "introduction" => "", "body" => "最後の話です。", "postscript" => "" },
    },
  ].freeze

  module_function

  # 単色のグレースケール PNG を書き出す（CRC も正しい、EPUBCheck が読める画像）
  def write_png(path, width, height)
    chunk = ->(type, data) { [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N") }
    raw = ("\x00".b + ("\x80".b * width)) * height
    png = "\x89PNG\r\n\x1A\n".b +
          chunk.call("IHDR".b, [width, height, 8, 0, 0, 0, 0].pack("NNCCCCC")) +
          chunk.call("IDAT".b, Zlib::Deflate.deflate(raw)) +
          chunk.call("IEND".b, "".b)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, png)
    path
  end

  # dir に小説を書き出す。sections で話の中身を、toc で目次の値を差し替えられる
  def write(dir, sections: SECTIONS, toc: {})
    section_dir = File.join(dir, "本文")
    FileUtils.mkdir_p(section_dir)
    subtitles = sections.each_with_index.map do |section, i|
      index = (i + 1).to_s
      File.write(File.join(section_dir, "#{index} #{section["subtitle"]}.yaml"),
                 YAML.dump(section.merge("index" => index, "href" => "/#{index}/")))
      { "index" => index, "href" => "/#{index}/", "chapter" => section["chapter"],
        "subchapter" => section["subchapter"], "subtitle" => section["subtitle"],
        "file_subtitle" => section["subtitle"], "subdate" => "2026-12-09 00:00:00" }
    end
    File.write(File.join(dir, "toc.yaml"), YAML.dump({
      "title" => "合成《ごうせい》の小説", "author" => "作者名",
      "toc_url" => "https://ncode.syosetu.com/n0000zz/", "story" => "あらすじの本文です。",
      "subtitles" => subtitles,
    }.merge(toc)))
    "#{dir}/"
  end
end

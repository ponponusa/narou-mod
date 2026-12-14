# encoding: utf-8
# 合成小説（ネット取得なし）を narou-mod の管理フォルダに登録する
require "yaml"
require "time"
src, root = ARGV
require File.join(src, "spec/support/epub_novel_fixture.rb")
sections = (1..30).map do |i|
  base = EpubNovelFixture::SECTIONS[(i - 1) % 3]
  base.merge("subtitle" => "第#{i}話　合成#{i}",
             "chapter" => (i % 10 == 1 ? "第#{i / 10 + 1}章" : ""),
             "element" => base["element"].merge("body" => (base["element"]["body"] + "\n") * 40))
end
file_title = "n0000zz 合成の小説"
dir = File.join(root, "小説データ", "小説家になろう", file_title)
EpubNovelFixture.write(dir, sections: sections)
now = Time.now
db = { 0 => { "id" => 0, "author" => "作者名", "title" => "合成の小説", "file_title" => file_title,
              "toc_url" => "https://ncode.syosetu.com/n0000zz/", "sitename" => "小説家になろう",
              "novel_type" => 1, "end" => true, "last_update" => now, "new_arrivals_date" => now,
              "use_subdirectory" => false, "tags" => [], "ncode" => "n0000zz", "domain" => "ncode.syosetu.com" } }
File.write(File.join(root, ".narou", "database.yaml"), YAML.dump(db))
puts dir

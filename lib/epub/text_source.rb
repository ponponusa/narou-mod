# frozen_string_literal: true

require "lib/novel/novelsetting"
require "lib/output/inspector"
require "lib/conversion/illustration"
require "lib/epub/converter"
require "lib/epub/aozora"
require "lib/epub/plain_text"

module EpubBuilder
  #
  # テキストファイルを整形して中間表現の本文を作る（試作: テキストファイル経路のみ）
  #
  # NovelConverter.convert_file と convert_main_for_text の流れをなぞる。
  # 小説ごとの converter.rb はまだ読まない（決定: 新経路では before だけ呼ぶ）。
  #
  class TextSource
    # cover は表紙の画像のファイル名（小説のフォルダからの相対パス）。なければ nil
    # toc_url は管理小説の目次の URL（EPUB の ID に使う）。テキストファイルでは nil
    Result = Struct.new(:title, :author, :body, :unknown_chuki, :use_dakuten_font, :setting, :cover, :toc_url,
                        keyword_init: true)

    def self.convert_file(path, ignore_force: true, ignore_default: true)
      archive_path = "#{File.dirname(path)}/"
      setting = NovelSetting.create(archive_path, ignore_force, ignore_default)
      setting.author = ""
      setting.title = File.basename(path)
      text = File.open(path, "r:BOM|UTF-8", &:read).gsub("\r", "")
      new(setting).convert(text)
    end

    def initialize(setting)
      @setting = setting
      @inspector = Inspector.new(setting)
      @illustration = Illustration.new(setting, @inspector)
      @converter = EpubConverter.new(setting, @inspector, @illustration)
    end

    def convert(text)
      converted = @converter.convert(text, "textfile")
      unknown = []
      converted = IR.seal_ruby(Aozora.to_ir(converted) { |chuki| unknown << chuki })
      title, author, body = converted.split("\n", 3)
      Result.new(
        # 表題・著者名はメタデータにも使うので目印を文字に直す
        title: PlainText.label(title.to_s), author: PlainText.label(author.to_s), body: body.to_s,
        unknown_chuki: unknown.uniq,
        use_dakuten_font: @converter.use_dakuten_font,
        setting: @setting
      )
    end
  end
end

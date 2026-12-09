# frozen_string_literal: true

require "lib/epub/image_info"

module EpubBuilder
  #
  # 挿絵と表紙の画像を EPUB に入れる
  #
  # 画像の場所は小説のフォルダ（テキストファイルならそのファイルのフォルダ）からの相対パス。
  # 本文はダウンロードした内容なので、フォルダの外のファイル（../ や絶対パス、外を指すシンボリックリンク）と
  # URL は入れない。入れられない画像は警告にして、<img> を出さない。
  #
  class ImageStore
    Image = Struct.new(:href, :item, :single_page, keyword_init: true)

    # 単ページにする大きさ。preset/AozoraEpub3.ini の SinglePageSizeW・SinglePageSizeH・SinglePageWidth と同じ
    SINGLE_PAGE_SIZE_W = 400
    SINGLE_PAGE_SIZE_H = 600
    SINGLE_PAGE_WIDTH = 600

    URL = /\A[a-z][a-z0-9+.-]+:/i

    attr_reader :warnings

    def initialize(package, root)
      @package = package
      @root = File.realpath(root)
      @by_arg = {}
      @by_path = {}
      @warnings = []
    end

    # 挿絵の目印の引数から画像を引く。入れられなければ nil
    def resolve(arg)
      return @by_arg[arg] if @by_arg.key?(arg)

      @by_arg[arg] = load(arg, "挿絵")
    end

    # 表紙の画像を入れ、本文からの href を返す。入れられなければ nil
    def add_cover(filename)
      image = load(filename, "表紙") or return nil
      image.item.properties = "cover-image"
      image.href
    end

    private

    def load(arg, label)
      return skip(label, arg, "URL の画像は入れません") if arg.match?(URL)

      path = real_path(File.expand_path(arg, @root)) or return skip(label, arg, "ファイルが見つかりません")
      return skip(label, arg, "小説のフォルダの外にあります") unless path.start_with?(@root + File::SEPARATOR)
      return @by_path[path] if @by_path.key?(path)

      bytes = File.binread(path)
      info = ImageInfo.read(bytes) or return skip(label, arg, "PNG・JPEG・GIF ではないか、壊れています")
      href = format("image/i%04d.%s", @by_path.size + 1, info.ext)
      item = @package.add_image(href, media_type: info.media_type, body: bytes)
      @by_path[path] = Image.new(href: href, item: item, single_page: single_page?(info))
    end

    def real_path(path)
      File.realpath(path) if File.file?(path)
    rescue SystemCallError
      nil
    end

    def single_page?(info)
      (info.width >= SINGLE_PAGE_SIZE_W && info.height >= SINGLE_PAGE_SIZE_H) || info.width >= SINGLE_PAGE_WIDTH
    end

    def skip(label, arg, reason)
      @warnings << "#{label}を入れられませんでした（#{reason}）: #{arg}"
      nil
    end
  end
end

# frozen_string_literal: true

module EpubBuilder
  #
  # 画像の種類と縦横を、ファイルの先頭のバイトから読む（画像処理の gem は使わない。D6）
  #
  # 種類は拡張子ではなく中身で決める。EPUB の基本の画像のうち PNG・JPEG・GIF だけを扱い、
  # それ以外（BMP など）や壊れたファイルは nil を返す。
  #
  module ImageInfo
    Info = Struct.new(:media_type, :ext, :width, :height, keyword_init: true)

    PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b
    # 縦横を持つ SOF マーカー（DHT の C4、JPG の C8、DAC の CC を除く）
    JPEG_SOF = ((0xC0..0xCF).to_a - [0xC4, 0xC8, 0xCC]).freeze
    # 長さを持たないマーカー（TEM、RST0〜7）
    JPEG_STANDALONE = ([0x01] + (0xD0..0xD7).to_a).freeze

    module_function

    def read(bytes)
      bytes = bytes.b
      info =
        if bytes.start_with?(PNG_SIGNATURE) && bytes[12, 4] == "IHDR"
          build("image/png", "png", *bytes[16, 8].to_s.unpack("NN"))
        elsif bytes.start_with?("GIF87a", "GIF89a")
          build("image/gif", "gif", *bytes[6, 4].to_s.unpack("vv"))
        elsif bytes.start_with?("\xFF\xD8".b)
          jpeg(bytes)
        end
      info if info && info.width.to_i.positive? && info.height.to_i.positive?
    end

    def build(media_type, ext, width, height)
      Info.new(media_type: media_type, ext: ext, width: width, height: height)
    end

    # セグメントを長さで飛ばしながら SOF を探す。APP1（Exif）の中の縮小画像の SOF は読まない
    def jpeg(bytes)
      pos = 2
      while pos < bytes.bytesize
        return nil unless bytes.getbyte(pos) == 0xFF

        pos += 1 while bytes.getbyte(pos) == 0xFF
        marker = bytes.getbyte(pos)
        pos += 1
        next if JPEG_STANDALONE.include?(marker)
        # 画像データ（SOS）や終わり（EOI）より前に SOF がなければ読めない
        return nil if marker.nil? || marker == 0xD9 || marker == 0xDA

        length = bytes[pos, 2].to_s.unpack1("n")
        return nil if length.nil? || length < 2
        return build("image/jpeg", "jpg", *bytes[pos + 3, 4].to_s.unpack("nn").reverse) if JPEG_SOF.include?(marker)

        pos += length
      end
      nil
    end
  end
end

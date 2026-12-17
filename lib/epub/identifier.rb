# frozen_string_literal: true

require "digest"

module EpubBuilder
  #
  # EPUB の dc:identifier（urn:uuid:...）を作る
  #
  # 同じ作品なら何度変換しても同じ ID になるようにする。ID が変わると、端末や calibre が
  # 更新した EPUB を別の本として扱い、しおりや既読位置が引き継がれないため。
  #
  # - 管理小説: 目次の URL（toc_url）から UUID v5（URL 名前空間、RFC 9562）を作る。
  #   タイトルの日付付与（enable_add_date_to_title）や作者によるタイトル変更があっても変わらない。
  #   http と https、末尾のスラッシュの違いでは変わらないよう、https と末尾スラッシュなしにそろえる。
  # - URL のないもの（テキストファイル）: AozoraEpub3 と同じく「タイトル-作者」から作る。
  #   Java の UUID.nameUUIDFromBytes と同じ（UTF-8 の MD5 による UUID v3、名前空間なし）。
  #
  module Identifier
    # RFC 9562 の URL 名前空間
    NAMESPACE_URL = "6ba7b811-9dad-11d1-80b4-00c04fd430c8"

    module_function

    def for_source(source)
      url = source.respond_to?(:toc_url) ? source.toc_url.to_s.strip : ""
      return from_url(url) unless url.empty?

      from_title_author(source.title, source.author)
    end

    def from_url(url)
      "urn:uuid:#{format_uuid(uuid_v5(NAMESPACE_URL, normalize_url(url)))}"
    end

    # AozoraEpub3 の Epub3Writer と同じ ID（narou は -Dfile.encoding=UTF-8 で AozoraEpub3 を動かす）
    def from_title_author(title, author)
      "urn:uuid:#{format_uuid(versioned(Digest::MD5.digest("#{title}-#{author}".encode(Encoding::UTF_8)), 3))}"
    end

    def normalize_url(url)
      url.sub(%r{\Ahttps?://}i, "https://").sub(%r{/+\z}, "")
    end

    def uuid_v5(namespace, name)
      ns = [namespace.delete("-")].pack("H*")
      versioned(Digest::SHA1.digest(ns + name.to_s.encode(Encoding::UTF_8).b)[0, 16], 5)
    end

    # 16 バイトに版と変種（RFC 4122/9562）を書き込む
    def versioned(bytes, version)
      b = bytes.bytes
      b[6] = (b[6] & 0x0f) | (version << 4)
      b[8] = (b[8] & 0x3f) | 0x80
      b.pack("C*")
    end

    def format_uuid(bytes)
      bytes.unpack1("H*").sub(/\A(\h{8})(\h{4})(\h{4})(\h{4})(\h{12})\z/, '\1-\2-\3-\4-\5')
    end
  end
end

# frozen_string_literal: true

#
# EPUB 生成用の中間表現（本文中に埋め込む目印）
#
# 整形処理は文字列に gsub を繰り返すため、XHTML のタグを途中で入れると
# 後段の処理（全角化・漢数字化など）がタグを壊す。そこで ASCII と数字を
# 含まない文字だけで目印を作る。
#
#   目印 = OPEN + 種類(1文字) + 引数(任意) + CLOSE
#
# 引数は CLOSE を含まない文字列。ルビは「親文字 + SEP + ルビ」を引数に持つ。
# 親文字とルビには縦中横などの目印が入りうるので、その OPEN・CLOSE・SEP は
# 入れ子用の文字（NESTED）に置き換えて持ち、取り出すときに戻す。
#
# 区切りの文字（OPEN・CLOSE・SEP・NESTED）は Unicode の非文字（U+FDD0〜）を使い、
# 入力からはこれだけを取り除く。種類と字数は私用領域の文字だが、区切りの文字の
# 内側でしか意味を持たないので、本文の外字（私用領域の文字）とはぶつからない。
#
module EpubBuilder
  module IR
    OPEN = "\u{FDD0}"
    CLOSE = "\u{FDD1}"
    SEP = "\u{FDD2}"
    NESTED = { OPEN => "\u{FDD3}", CLOSE => "\u{FDD4}", SEP => "\u{FDD5}" }.freeze
    UNNESTED = NESTED.invert.freeze
    # 区切りの文字に使う非文字の範囲。テキストの交換には使われない
    NONCHARACTER_PATTERN = /[\u{FDD0}-\u{FDEF}]/
    PUA_PATTERN = /[\u{E000}-\u{F8FF}]/

    KINDS = {
      page_break: "\u{E100}",       # ［＃改ページ］
      page_break_auto: "\u{E101}",  # ［＃改頁］（空行から自動生成）
      indent: "\u{E102}",           # ［＃N字下げ］（引数: 字数）
      half_space: "\u{E103}",       # ［＃二分アキ］
      zws: "\u{E104}",              # ［＃zws］
      ruby: "\u{E105}",             # ｜親文字《ルビ》（引数: 親文字 SEP ルビ）
      link: "\u{E106}",             # <a href>（引数: URL）。リンク文字が続き link_end で閉じる
      illust: "\u{E107}",           # ［＃挿絵（path）入る］（引数: パス）
      vbar: "\u{E108}",             # ※［＃縦線］（文字としての｜）
      ldaq: "\u{E109}",             # ※［＃始め二重山括弧］（文字としての《）
      rdaq: "\u{E10A}",             # ※［＃終わり二重山括弧］（文字としての》）
      kome: "\u{E10B}",             # ※［＃米印、1-2-8］（文字としての※）
      midashi: "\u{E110}",          # ［＃中見出し］
      midashi_end: "\u{E111}",
      big_midashi: "\u{E112}",      # ［＃大見出し］
      big_midashi_end: "\u{E113}",
      introduction: "\u{E114}",     # ［＃ここから前書き］
      introduction_end: "\u{E115}",
      postscript: "\u{E116}",       # ［＃ここから後書き］
      postscript_end: "\u{E117}",
      sesame: "\u{E118}",           # ［＃傍点］
      sesame_end: "\u{E119}",
      tcy: "\u{E11A}",              # ［＃縦中横］
      tcy_end: "\u{E11B}",
      dakuten: "\u{E11C}",          # ［＃濁点］
      dakuten_end: "\u{E11D}",
      bold: "\u{E11E}",             # ［＃太字］
      bold_end: "\u{E11F}",
      italic: "\u{E120}",           # ［＃斜体］
      italic_end: "\u{E121}",
      strike: "\u{E122}",           # ［＃取消線］
      strike_end: "\u{E123}",
      link_end: "\u{E124}",
    }.freeze

    KIND_NAMES = KINDS.invert.freeze

    # 引数を持つ目印の種類
    WITH_ARG = %i(indent ruby link illust).freeze

    # 字数などの小さな整数も私用領域の文字で表す（後段の漢数字化を避ける）
    DIGIT_BASE = 0xF000

    TOKEN_PATTERN = /#{OPEN}(.)([^#{CLOSE}]*)#{CLOSE}/o

    module_function

    def tag(kind, arg = nil)
      char = KINDS.fetch(kind)
      "#{OPEN}#{char}#{arg}#{CLOSE}"
    end

    def indent(count)
      tag(:indent, encode_int(count))
    end

    def ruby(base, rt)
      tag(:ruby, "#{nest(base)}#{SEP}#{nest(rt)}")
    end

    # ルビの引数を [親文字, ルビ] に分け、入れ子の目印を戻す
    def ruby_parts(arg)
      arg.split(SEP, 2).map { |part| part.gsub(/[#{UNNESTED.keys.join}]/o, UNNESTED) }
    end

    def nest(text)
      text.gsub(/[#{OPEN}#{CLOSE}#{SEP}]/o, NESTED)
    end

    # ルビの目印ができた後で引数の中に生まれた目印（Aozora.to_ir が注記から作るものなど）を
    # 入れ子用の文字に置き換える。目印の対応を数えてルビの終わりを探す
    def seal_ruby(text)
      head = OPEN + KINDS[:ruby]
      result = +""
      pos = 0
      while (start = text.index(head, pos))
        depth = 0
        finish = (start...text.length).find do |i|
          depth += 1 if text[i] == OPEN
          depth -= 1 if text[i] == CLOSE
          depth.zero?
        end
        inner = text[(start + head.length)...finish]
        result << text[pos...start] << head << inner.gsub(/[#{OPEN}#{CLOSE}]/o, NESTED) << CLOSE
        pos = finish + 1
      end
      result << text[pos..]
    end

    def encode_int(int)
      (DIGIT_BASE + int).chr(Encoding::UTF_8)
    end

    def decode_int(str)
      str.ord - DIGIT_BASE
    end

    # 未信頼の入力に含まれる非文字（区切りの文字と同じ範囲）を取り除く。
    # 私用領域の文字は外字として使われるので残す
    def sanitize(text)
      text.gsub(NONCHARACTER_PATTERN, "")
    end

    # 目印を順に取り出す。ブロックには (種類, 引数) を渡し、戻り値で置き換える
    def replace_tokens(text)
      text.gsub(TOKEN_PATTERN) do
        kind = KIND_NAMES[Regexp.last_match(1)]
        raise ArgumentError, "unknown IR token: U+#{Regexp.last_match(1).ord.to_s(16)}" unless kind

        yield kind, Regexp.last_match(2)
      end
    end
  end
end

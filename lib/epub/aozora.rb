# frozen_string_literal: true

require "lib/epub/ir"

#
# 青空文庫形式の注記と中間表現（IR）の対応表
#
# - to_ir: replace.txt などで利用者が書いた注記を、表にあるものだけ目印に直す。
#          表にない注記は文字のまま残し、ブロックに渡して知らせる。
# - from_ir: 目印を青空文庫形式に戻す。試作では、整形結果が従来の変換と
#            一致することを golden ファイルで確かめるために使う。
#
module EpubBuilder
  module Aozora
    # 引数を持たない目印と注記の対応
    SIMPLE = {
      page_break: "［＃改ページ］",
      page_break_auto: "［＃改頁］",
      half_space: "［＃二分アキ］",
      zws: "［＃zws］",
      vbar: "※［＃縦線］",
      ldaq: "※［＃始め二重山括弧］",
      rdaq: "※［＃終わり二重山括弧］",
      kome: "※［＃米印、1-2-8］",
      midashi: "［＃中見出し］",
      midashi_end: "［＃中見出し終わり］",
      big_midashi: "［＃大見出し］",
      big_midashi_end: "［＃大見出し終わり］",
      introduction: "［＃ここから前書き］",
      introduction_end: "［＃ここで前書き終わり］",
      postscript: "［＃ここから後書き］",
      postscript_end: "［＃ここで後書き終わり］",
      sesame: "［＃傍点］",
      sesame_end: "［＃傍点終わり］",
      tcy: "［＃縦中横］",
      tcy_end: "［＃縦中横終わり］",
      dakuten: "［＃濁点］",
      dakuten_end: "［＃濁点終わり］",
      bold: "［＃太字］",
      bold_end: "［＃太字終わり］",
      italic: "［＃斜体］",
      italic_end: "［＃斜体終わり］",
      strike: "［＃取消線］",
      strike_end: "［＃取消線終わり］",
      link_end: "</a>",
    }.freeze

    SIMPLE_INVERT = SIMPLE.invert.freeze
    CHUKI_PATTERN = /※?［＃[^］\n]+］/
    INDENT_PATTERN = /\A［＃([０-９]+)字下げ］\z/

    module_function

    def from_ir(text)
      IR.replace_tokens(text) do |kind, arg|
        case kind
        when :indent then "［＃#{to_zenkaku(IR.decode_int(arg))}字下げ］"
        when :ruby
          base, rt = IR.ruby_parts(arg)
          "｜#{from_ir(base)}《#{from_ir(rt)}》"
        when :link then %(<a href="#{arg}">)
        when :illust then "［＃挿絵（#{arg}）入る］"
        else SIMPLE.fetch(kind)
        end
      end
    end

    def to_ir(text)
      text.gsub(CHUKI_PATTERN) do |chuki|
        if (kind = SIMPLE_INVERT[chuki])
          IR.tag(kind)
        elsif (m = INDENT_PATTERN.match(chuki))
          IR.indent(m[1].tr("０-９", "0-9").to_i)
        else
          yield chuki if block_given?
          chuki
        end
      end
    end

    def to_zenkaku(int)
      int.to_s.tr("0-9", "０-９")
    end
  end
end

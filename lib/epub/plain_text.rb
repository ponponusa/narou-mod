# frozen_string_literal: true

require "lib/epub/ir"

module EpubBuilder
  #
  # 中間表現から注記なしのプレーンテキストを作る（決定: 新経路の .txt 出力）
  #
  module PlainText
    # 濁点は文字に戻す（XHTML では結合用の濁点を付けて表示する）
    LITERAL = { vbar: "｜", ldaq: "《", rdaq: "》", kome: "※", dakuten_end: "゛" }.freeze
    STRIP_LINE = %i(page_break page_break_auto introduction introduction_end postscript postscript_end).freeze

    module_function

    def document(title:, author:, body:)
      lines = body.each_line(chomp: true).reject { |line| strip_line?(line) }.map { |line| line(line) }
      [title, author, "", *lines].join("\n") + "\n"
    end

    # 1 行分の目印を文字に直す。ルビは「親文字（ルビ）」にする
    def line(text)
      IR.replace_tokens(text) do |kind, arg|
        case kind
        when :indent then "　" * IR.decode_int(arg)
        when :ruby
          base, rt = IR.ruby_parts(arg)
          "#{line(base)}（#{line(rt)}）"
        when :illust then "［挿絵: #{arg}］"
        else LITERAL.fetch(kind, "")
        end
      end
    end

    # 表題・著者名など、属性値やメタデータに使う文字列。ルビは親文字だけ残す
    def label(text)
      label_text(text).strip
    end

    def label_text(text)
      IR.replace_tokens(text) do |kind, arg|
        case kind
        when :ruby then label_text(IR.ruby_parts(arg).first)
        else LITERAL.fetch(kind, "")
        end
      end
    end

    def strip_line?(line)
      kinds = []
      rest = IR.replace_tokens(line) { |kind, _| kinds << kind; "" }
      rest.strip.empty? && !kinds.empty? && kinds.all? { |k| STRIP_LINE.include?(k) }
    end
  end
end

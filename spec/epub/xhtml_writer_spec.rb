# frozen_string_literal: true

require_relative "../spec_helper"
require "nokogiri"
require "lib/epub/ir"
require "lib/epub/xhtml_writer"

#
# golden の 20 ケースでは通らない書き出しを、目印を直接与えて確かめる
#
describe EpubBuilder::XhtmlWriter do
  ir = EpubBuilder::IR

  def write(body)
    writer = described_class.new
    pages = writer.write(body)
    [pages, writer]
  end

  def parse(html)
    Nokogiri::XML("<body>#{html}</body>", &:strict)
  end

  it "前書き・後書きを div で囲む" do
    body = [ir.tag(:introduction), "前書きの文", ir.tag(:introduction_end), "本文",
            ir.tag(:postscript), "後書きの文", ir.tag(:postscript_end)].join("\n")
    pages, = write(body)
    doc = parse(pages.first.body)
    expect(doc.at_css("div.introduction p").text).to eq "前書きの文"
    expect(doc.at_css("div.postscript p").text).to eq "後書きの文"
    expect(doc.xpath("/body/p").map(&:text)).to eq ["本文"]
  end

  it "行をまたぐ装飾は行末で閉じて次の行で開き直す" do
    body = "#{ir.tag(:bold)}一行目\n\n二行目#{ir.tag(:bold_end)}"
    pages, = write(body)
    html = pages.first.body
    parse(html) # 厳密な XML として読めること
    expect(html).to eq [
      %(<p><span class="b">一行目</span></p>),
      "<p><br /></p>",
      %(<p><span class="b">二行目</span></p>),
    ].join("\n")
  end

  it "本文の <&\" をエスケープする" do
    pages, = write(%(a<b>&"c"))
    expect(pages.first.body).to eq "<p>a&lt;b&gt;&amp;&quot;c&quot;</p>"
  end

  it "http/https 以外の URL はリンクにしない" do
    body = "#{ir.tag(:link, 'javascript:alert(1)')}押す#{ir.tag(:link_end)}" \
           "#{ir.tag(:link, 'https://example.com/?a=1&b=2')}見る#{ir.tag(:link_end)}"
    pages, = write(body)
    doc = parse(pages.first.body)
    links = doc.css("a")
    expect(links.size).to eq 1
    expect(links.first["href"]).to eq "https://example.com/?a=1&b=2"
    expect(doc.text).to eq "押す見る"
  end

  it "濁点・斜体・取消線・挿絵を書き出す" do
    body = "#{ir.tag(:dakuten)}あ#{ir.tag(:dakuten_end)}#{ir.tag(:italic)}い#{ir.tag(:italic_end)}" \
           "#{ir.tag(:strike)}う#{ir.tag(:strike_end)}\n#{ir.tag(:illust, '挿絵/1.jpg')}"
    pages, writer = write(body)
    doc = parse(pages.first.body)
    # 濁点は結合用の濁点（U+3099）を親の字の直後に付けて表す
    expect(doc.at_css("span.dakuten").text).to eq "あ\u3099"
    expect(doc.at_css("span.i").text).to eq "い"
    expect(doc.at_css("span.strike").text).to eq "う"
    expect(doc.at_css("img.illust")["src"]).to eq "挿絵/1.jpg"
    expect(writer.warnings).to eq []
  end

  it "ルビの親文字とルビの中の装飾も書き出す" do
    base = "なに#{ir.tag(:tcy)}!?#{ir.tag(:tcy_end)}"
    rt = "よ#{ir.tag(:dakuten)}み#{ir.tag(:dakuten_end)}"
    pages, writer = write("#{ir.ruby(base, rt)}だ")
    html = pages.first.body
    parse(html)
    expect(html).to eq %(<p><ruby>なに<span class="tcy">!?</span><rt>よ<span class="dakuten">み&#x3099;</span></rt></ruby>だ</p>)
    expect(writer.warnings).to eq []
  end

  [
    ["前書き", :introduction, ir.tag(:page_break_auto)],
    ["後書き", :postscript, ir.tag(:page_break)],
  ].each do |label, block, page_break|
    it "#{label}の途中の改ページでは、ページごとに #{label}の div を閉じて開き直す" do
      body = ["本文", ir.tag(block), page_break, "一行目", page_break, "", "二行目", page_break,
              ir.tag(:"#{block}_end"), "続き"].join("\n")
      pages, = write(body)
      docs = pages.map { |page| parse(page.body) }
      klass = block.to_s
      expect(docs.map { |doc| doc.css("div.#{klass} p").map(&:text) }).to eq [[], ["一行目"], ["二行目"], []]
      expect(docs.map { |doc| doc.xpath("/body/p").map(&:text) }).to eq [["本文"], [], [], ["続き"]]
    end
  end

  it "改ページでファイルを分け、中見出しを目次に載せる" do
    body = ["一枚目", ir.tag(:page_break), "",
            "#{ir.indent(3)}#{ir.tag(:midashi)}見出し#{ir.ruby('漢字', 'かんじ')}#{ir.tag(:midashi_end)}",
            "", "本文"].join("\n")
    pages, = write(body)
    expect(pages.size).to eq 2
    expect(pages[1].headings.map(&:title)).to eq ["見出し漢字"]
    expect(parse(pages[1].body).at_css("h2.jisage_3 ruby rt").text).to eq "かんじ"
  end

  it "改ページをまたぐ装飾は、次のページの先頭で開き直す" do
    body = "#{ir.tag(:bold)}前のページ#{ir.tag(:sesame)}傍点\n#{ir.tag(:page_break)}\n" \
           "次のページ#{ir.tag(:sesame_end)}まで#{ir.tag(:bold_end)}\n#{ir.tag(:page_break)}\n装飾なし"
    pages, = write(body)
    expect(pages.map(&:body)).to eq [
      %(<p><span class="b">前のページ<em class="sesame">傍点</em></span></p>),
      %(<p><span class="b"><em class="sesame">次のページ</em>まで</span></p>),
      "<p>装飾なし</p>",
    ]
  end
end

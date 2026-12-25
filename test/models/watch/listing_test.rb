require "test_helper"

class Watch::ListingTest < ActiveSupport::TestCase
  test "an entry of RSS 2.0 has its five fields in plain text" do
    xml = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/"><channel><title>The blog</title>
        <item>
          <media:title>A picture</media:title>
          <title>Version 2 &amp; more</title>
          <link>https://example.com/v2</link>
          <guid isPermaLink="false">post-2</guid>
          <pubDate>Fri, 18 Dec 2026 09:15:00 +0900</pubDate>
          <description><![CDATA[<p>It is <b>faster</b> &amp; smaller.</p><script>alert(1)</script>]]></description>
        </item>
        <item><title>Version 1</title></item>
      </channel></rss>
    XML

    assert_equal [
      { id: "post-2", title: "Version 2 & more", link: "https://example.com/v2", updated: "2026-12-18T00:15:00Z", summary: "It is faster & smaller." },
      { id: nil, title: "Version 1", link: nil, updated: nil, summary: nil }
    ], payloads(read(xml))
  end

  test "RSS 1.0 keeps its items outside the channel" do
    items = read(<<~XML)
      <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel rdf:about="https://example.com/"><title>Old news</title></channel>
        <item rdf:about="https://example.com/1"><title>One</title><link>https://example.com/one</link><dc:date>2026-12-18T09:15:00+09:00</dc:date></item>
      </rdf:RDF>
    XML

    assert_equal [ { id: "https://example.com/1", title: "One", link: "https://example.com/one", updated: "2026-12-18T00:15:00Z", summary: nil } ], payloads(items)
  end

  test "an entry of Atom has its five fields, whatever the type of its texts" do
    items = read(<<~XML)
      <feed xmlns="http://www.w3.org/2005/Atom">
        <title>Status</title>
        <entry>
          <id>tag:example.com,2026:2</id><title type="html">Errors &amp;amp; delays</title>
          <link rel="self" href="https://example.com/2.atom"/><link href="https://example.com/2"/>
          <updated>2026-12-18T09:15:00+09:00</updated>
          <content type="html">&lt;p&gt;Fixed.&lt;/p&gt;</content>
        </entry>
        <entry>
          <id>tag:example.com,2026:1</id><title>1 &lt; 2</title><published>2026-12-17T00:00:00Z</published>
          <summary type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml">All <em>good</em></div></summary>
        </entry>
      </feed>
    XML

    assert_equal [
      { id: "tag:example.com,2026:2", title: "Errors & delays", link: "https://example.com/2", updated: "2026-12-18T00:15:00Z", summary: "Fixed." },
      { id: "tag:example.com,2026:1", title: "1 < 2", link: nil, updated: "2026-12-17T00:00:00Z", summary: "All good" }
    ], payloads(items)
  end

  test "an entry of JSON Feed has the same five fields" do
    items = read(<<~JSON)
      { "version": "https://jsonfeed.org/version/1.1", "title": "Notes", "items": [
        { "id": 2, "title": "Two", "url": "https://example.com/2", "date_published": "2026-12-18T09:15:00+09:00", "content_html": "<p>Hello &amp; welcome</p>" },
        { "id": "1", "external_url": "https://example.org/1", "content_text": "A < B" }
      ] }
    JSON

    assert_equal [
      { id: "2", title: "Two", link: "https://example.com/2", updated: "2026-12-18T00:15:00Z", summary: "Hello & welcome" },
      { id: "1", title: nil, link: "https://example.org/1", updated: nil, summary: "A < B" }
    ], payloads(items)
  end

  test "an entry of JSON Feed has text, also where the feed has something else" do
    entries = read('{ "version": "https://jsonfeed.org/version/1.1", "items": [ { "id": 1.50, "title": 2.0, "url": { "a": 1 }, "summary": 12 } ] }')

    assert_equal "1.50", entries.sole.id
    assert_equal [ { id: "1.50", title: "2.0", link: '{"a":1}', updated: nil, summary: "12" } ], payloads(entries)
  end

  test "an object of other JSON is the event as it was sent" do
    items = read('{ "data": { "deploys": [ { "id": 7, "cost": 10.00, "of": { "key": "a" } } ] } }', items_path: "data.deploys")

    assert_equal [ "7", '{"id":7,"cost":10.00,"of":{"key":"a"}}' ], [ items.sole.id, items.sole.body ]
  end

  test "the newest item is the first, unless the ids are numbers that grow" do
    { [ 9, 10, 11 ] => %w[ 11 10 9 ], [ 11, 10, 9 ] => %w[ 11 10 9 ], [ 9, 11, 10 ] => %w[ 9 11 10 ], [ "a", "b" ] => %w[ a b ], [ 1, "b" ] => %w[ 1 b ] }.each do |ids, read|
      assert_equal read, read(ids.map { { id: it } }.to_json).map(&:id)
    end
  end

  test "the id can be at a path of its own" do
    assert_equal %w[ b a ], read('[{"meta":{"uid":"b"}},{"meta":{"uid":"a"}}]', id_path: "meta.uid").map(&:id)
  end

  test "an entry without an id is told by its link and title together" do
    feed = ->(*titles) { "<rss><channel>#{titles.map { "<item><title>#{it}</title><link>https://example.com/</link></item>" }.join}</channel></rss>" }

    assert_equal 2, read(feed.call("One", "Two")).map(&:key).uniq.size
    assert_equal read(feed.call("One")).map(&:key), read(feed.call(" One\n")).map(&:key)
  end

  test "an entry with the id of another one is left out, and not without a word" do
    listing = ->(*guids) { Watch::Listing.of("<rss><channel>#{guids.map.with_index { |guid, index| "<item><guid>#{guid}</guid><title>#{index}</title></item>" }.join}</channel></rss>") }

    assert_equal %w[ 0 2 ], payloads(listing.call("a", "a", "b").items).pluck(:title)
    assert_equal "1 entry has the id of another one, so postie leaves it out.", listing.call("a", "a", "b").remark
    assert_equal "2 entries have the id of another one, so postie leaves them out.", listing.call("a", "a", "a").remark
    assert_nil listing.call("a", "b").remark
  end

  test "a date that is none stays as it is, and so does a year without end" do
    [ "soon", "1 Jan #{"9" * 100} 00:00:00 GMT" ].each do |date|
      assert_equal date, payloads(read("<rss><channel><item><pubDate>#{date}</pubDate></item></channel></rss>")).sole[:updated]
    end
  end

  test "a list with nothing in it is no fault" do
    [ "[]", '{"version":"https://jsonfeed.org/version/1.1","items":[]}', "<rss><channel/></rss>", '<feed xmlns="http://www.w3.org/2005/Atom"/>' ].each do |empty|
      assert_empty read(empty)
    end
  end

  {
    "no list at the path" => [ '{"data":{"deploys":[{"id":1}]}}', { items_path: "data.builds" }, "The answer has no list at data.builds. There is one at data.deploys." ],
    "no list at the top" => [ '{"a":[{"id":1}],"b":{"c":[{"id":1}]}}', {}, "The answer has no list at its top. There is one at a and at b.c." ],
    "a list that no path leads to, for a dot in a name" => [ '{"example.com":[{"id":1}],"b.c":{"d":[{"id":1}]}}', {}, "The answer has no list at its top." ],
    "no list anywhere" => [ '{"message":"hello"}', {}, "The answer has no list at its top." ],
    "items that are no objects" => [ "[1,2]", {}, "The list has items that are not objects with fields, so postie cannot tell them apart." ],
    "items without an id" => [ '[{"id":1},{"id":null},{"id":" "},{"id":[]}]', {}, "3 of 4 items have nothing in the field id, so postie cannot tell them apart. Give the path to a field that every item has." ],
    "ids that are not their own" => [ '[{"id":1},{"id":1}]', {}, "Some items have the same value in the field id, so postie cannot tell them apart. Give the path to a field that is different in each item." ],
    "JSON that breaks off" => [ '[{"id":1}', {}, "The answer begins like JSON, but it is not JSON in UTF-8." ],
    "JSON that is too deep" => [ "[{\"id\":1,\"a\":#{"[" * 100 + "]" * 100}}]", {}, "The answer has more than 90 levels inside each other, which is all that postie reads." ],
    "JSON in another encoding" => [ "[{\"id\":\"caf\xE9\"}]".b, {}, "The answer begins like JSON, but it is not JSON in UTF-8." ],
    "a web page" => [ "<!DOCTYPE html><html><body><p>Hi<br></body></html>", {}, "The answer is a web page, not a feed or JSON." ],
    "a web page in XML" => [ '<html xmlns="http://www.w3.org/1999/xhtml"><body/></html>', {}, "The answer is a web page, not a feed or JSON." ],
    "other XML" => [ "<note><to>you</to></note>", {}, "The answer is XML, but not RSS or Atom." ],
    "XML that breaks off" => [ "<rss><channel><item><guid>1</guid></item>", {}, "The answer is not JSON, and not a feed in whole, valid XML." ],
    "nothing" => [ "", {}, "The answer is not JSON, and not a feed in whole, valid XML." ]
  }.each do |what, (body, paths, reason)|
    test "#{what} is unreadable, in words" do
      assert_equal reason, unreadable(body, **paths)
    end
  end

  test "more items than the limit are refused, and not cut" do
    list = ->(size) { JSON.generate(Array.new(size) { |id| { id: } }) }

    assert_equal 2_000, read(list.call(2_000)).size
    assert_equal "The answer has 2,001 items, and postie reads at most 2,000. Watch a URL that lists fewer.", unreadable(list.call(2_001))
  end

  test "repeated entries count for the limit, because postie has to read each of them" do
    { "<rss><channel>%s</channel></rss>" => "<item/>", '<feed xmlns="http://www.w3.org/2005/Atom">%s</feed>' => "<entry/>", '{"version":"https://jsonfeed.org/version/1.1","items":[%s{}]}' => "{}," }.each do |feed, entry|
      assert_match "The answer has #{feed.include?("[") ? "2,002" : "2,001"} items, and postie reads at most 2,000.", unreadable(format(feed, entry * 2_001))
    end
  end

  test "an answer that takes too long to read, or too much memory, is refused, and so is one that shows a fault of postie" do
    stub_const(Watch::Listing, :TIME_LIMIT, 1) do
      {
        "sleep" => "postie could not read the answer within 1 seconds. Watch a URL that lists less.",
        "Process.kill(:KILL, $$)" => "The answer is too much for postie to read. Watch a URL that lists less.",
        "puts %({\"error\":\"NoMethodError\"})" => "postie could not read the answer, because of a fault of its own. The log of postie says which."
      }.each do |code, reason|
        stub_const(Watch::Listing, :COMMAND, [ RbConfig.ruby, "--disable-gems", "-e", "$stdin.read; #{code}" ]) do
          log = capture_log { assert_equal reason, Timeout.timeout(15) { unreadable("[]") } }
          assert_equal code != "sleep", log.include?("postie could not read an answer"), code
        end
      end
    end
  end

  # Nokogiri looks for every namespace of the root when nobody says which ones a path has, in a time that grows with their square.
  test "a feed with a hundred thousand namespaces is read like any other" do
    namespaces = Array.new(100_000) { "xmlns:a#{it}='u'" }.join(" ")

    [ "<rss #{namespaces}><channel><item><guid>1</guid></item></channel></rss>", "<feed xmlns='http://www.w3.org/2005/Atom' #{namespaces}><entry><id>1</id></entry></feed>" ].each do |feed|
      assert_equal "1", read(feed).sole.id
    end
  end

  test "a number without end is refused, but not the same digits in a text" do
    digits = "9" * 1_001

    [ "[{\"id\":#{digits}}]", "[{\"id\":1,\"a\":[-#{digits}.5]}]", "[{\"id\":\"\\\"#{digits}\",\"a\":#{digits}}]" ].each do |json|
      assert_equal "The answer has a number of more than 1,000 digits, which is more than postie reads.", unreadable(json)
    end
    assert_equal digits, read("[{\"id\":\"#{digits}\",\"a\":#{digits.chop}}]").sole.id
  end

  test "the sample of a listing is the beginning of its newest item" do
    assert_equal "{\n  \"id\": 2,\n  \"cost\": 10.00\n}", Watch::Listing.of('[{"id":2,"cost":10.00},{"id":1}]').sample
    assert_equal 2_000, Watch::Listing.of(JSON.generate([ { id: 1, text: "a" * 3_000 } ])).sample.size
    assert_nil Watch::Listing.of("[]").sample
  end

  # An HTML parser opens each of these <b> again in each paragraph.
  test "HTML that a parser makes a gigabyte of is read like any other" do
    html = "<p>#{Array.new(380) { "<b a#{it}=1>" }.join}x#{"<p>x" * 10_000}"
    before = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)

    assert_equal 10_001, summary_of(html).count("x")
    assert_operator Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - before, :<, 1
  end

  { "<p>One</p><p>Two<br>Three</p>" => "One\n\nTwo\nThree", "<DIV>One</DIV>Two" => "One\nTwo", "1 < 2 &amp; 3 > 2" => "1 < 2 & 3 > 2", "caf&eacute; &#8217; &check; &lt;b&gt;" => "café ’ ✓ <b>",
    "<a title=\"a > b\" href='x'>One</a> <img alt='>'>two" => "One two", "<a title = \n \"a > b\">One</a><b a==\">\">two</b> <a =\">\">three" => "One\">two \">three",
    "One<!--> two<!---> three<!-- no --!> four<!-- no -- > no" => "One two three four", "<p don't>One</p>'" => "One\n'", "One<!-- <p>no > --> two<!-- no" => "One two",
    "<script>if (a < b) { '<p>' }</script>One<STYLE type=a>p > a {}</STYLE> two<script>no" => "One two", "<!DOCTYPE html><?php no ?>One</ no>" => "One", "One<p title=\"no>" => "One", "One<script>a</scripts></script b=\">\"> two</" => "One two</", "<<b>b>One" => "<b>One" }.each do |html, text|
    test "the text of #{html}" do
      assert_equal text, summary_of(html)
    end
  end

  test "XML with entities of its own is refused, before they become text" do
    bomb = "<!DOCTYPE rss [<!ENTITY a \"#{"a" * 10}\"><!ENTITY b \"#{"&a;" * 10}\"><!ENTITY c \"#{"&b;" * 10}\">]><rss><channel><item><title>&c;</title></item></channel></rss>"

    assert_equal "The answer defines XML entities of its own, which postie does not read.", unreadable(bomb)
  end

  test "XML opens no file" do
    Tempfile.create("secret") do |file|
      file.write("s3cret") && file.flush

      [ "<!ENTITY a SYSTEM \"file://#{file.path}\">", "<!ENTITY % a SYSTEM \"file://#{file.path}\"> %a;" ].each do |entity|
        xml = "<!DOCTYPE rss [#{entity}]><rss><channel><item><title>&a;</title></item></channel></rss>"
        assert_equal "The answer defines XML entities of its own, which postie does not read.", unreadable(xml)
      end
    end
  end

  test "a document type alone is no fault" do
    doctype = '<!DOCTYPE rss PUBLIC "-//Netscape Communications//DTD RSS 0.91//EN" "http://127.0.0.1:1/rss-0.91.dtd">'

    assert_equal "Hi", payloads(read("#{doctype}<rss><channel><item><title>Hi</title></item></channel></rss>")).sole[:title]
  end

  test "HTML can be as deep as it likes" do
    assert_equal "deep", summary_of("<div>" * 1_000 + "deep")
  end

  private
    def read(body, **paths)
      Watch::Listing.of(body, **paths).items
    end

    def summary_of(html)
      Watch::Listing::Entry::Html.new(html).to_s.strip
    end

    def payloads(items)
      items.map { JSON.parse(it.body, symbolize_names: true) }
    end

    def unreadable(body, **paths)
      assert_raises(Watch::Unreadable) { read(body, **paths) }.message
    end
end

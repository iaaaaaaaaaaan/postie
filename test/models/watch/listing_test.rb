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
    ], read(xml).map(&:payload)
  end

  test "RSS 1.0 keeps its items outside the channel" do
    items = read(<<~XML)
      <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel rdf:about="https://example.com/"><title>Old news</title></channel>
        <item rdf:about="https://example.com/1"><title>One</title><link>https://example.com/one</link><dc:date>2026-12-18T09:15:00+09:00</dc:date></item>
      </rdf:RDF>
    XML

    assert_equal [ { id: "https://example.com/1", title: "One", link: "https://example.com/one", updated: "2026-12-18T00:15:00Z", summary: nil } ], items.map(&:payload)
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
    ], items.map(&:payload)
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
    ], items.map(&:payload)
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

  test "an entry that a feed lists twice counts once" do
    assert_equal 1, read("<rss><channel>#{"<item><guid>1</guid></item>" * 2}</channel></rss>").size
  end

  test "a list with nothing in it is no fault" do
    [ "[]", '{"version":"https://jsonfeed.org/version/1.1","items":[]}', "<rss><channel/></rss>", '<feed xmlns="http://www.w3.org/2005/Atom"/>' ].each do |empty|
      assert_empty read(empty)
    end
  end

  {
    "no list at the path" => [ '{"data":{"deploys":[{"id":1}]}}', { items_path: "data.builds" }, "The answer has no list at data.builds. There is one at data.deploys." ],
    "no list at the top" => [ '{"a":[{"id":1}],"b":{"c":[{"id":1}]}}', {}, "The answer has no list at its top. There is one at a and at b.c." ],
    "no list anywhere" => [ '{"message":"hello"}', {}, "The answer has no list at its top." ],
    "items that are no objects" => [ "[1,2]", {}, "The list has items that are not objects with fields, so postie cannot tell them apart." ],
    "items without an id" => [ '[{"id":1},{"id":null},{"id":" "},{"id":[]}]', {}, "3 of 4 items have no id at id." ],
    "ids that are not their own" => [ '[{"id":1},{"id":1}]', {}, "Some items have the same id at id, so postie cannot tell them apart." ],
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

    assert_equal "Hi", read("#{doctype}<rss><channel><item><title>Hi</title></item></channel></rss>").sole.payload[:title]
  end

  test "HTML that is too deep to read stays as it is" do
    html = "<div>" * 1_000 + "deep"

    assert_equal html, read(JSON.generate(version: "https://jsonfeed.org/version/1", items: [ { id: "1", content_html: html } ])).sole.payload[:summary]
  end

  private
    def read(body, **paths)
      Watch::Listing.of(body, **paths).items
    end

    def unreadable(body, **paths)
      assert_raises(Watch::Unreadable) { read(body, **paths) }.message
    end
end

# The entries of RSS 2.0 (https://www.rssboard.org/rss-specification), RSS 1.0 (https://web.resource.org/rss/1.0/spec) and
# Atom (https://www.rfc-editor.org/rfc/rfc4287).
class Watch::Listing::Feed < Watch::Listing::Reader
  # Nothing outside the document is read, and one that is cut off is an error.
  OPTIONS = Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NONET
  ITEMS = "./*[local-name() = 'item'] | ./*[local-name() = 'channel']/*[local-name() = 'item']"
  ENTRIES = "./*[local-name() = 'entry' and namespace-uri() = namespace-uri(..)]"
  NAMESPACES = {
    "content" => "http://purl.org/rss/1.0/modules/content/", "dc" => "http://purl.org/dc/elements/1.1/", "rdf" => "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
  }
  NOT_WEB_PAGES = "The answer is a web page, not a feed or JSON."
  WEB_PAGE = /\A(\xEF\xBB\xBF)?\s*(<!doctype html|<html|<head|<body)/in

  def initialize(xml)
    @xml = xml
  end

  private
    def read
      parse

      case @document.root.name
      when "rss", "RDF" then all(ITEMS).map { |item| rss_entry item }
      when "feed" then all(ENTRIES).map { |entry| atom_entry entry }
      when "html" then unreadable NOT_WEB_PAGES
      else unreadable "The answer is XML, but not RSS or Atom."
      end
    end

    def parse
      @document = Nokogiri::XML(@xml, nil, nil, OPTIONS)
      # A few entities inside each other make a huge text of a small document.
      unreadable "The answer defines XML entities of its own, which postie does not read." if @document.internal_subset&.children&.any?(Nokogiri::XML::EntityDecl)
    rescue Nokogiri::XML::SyntaxError
      unreadable @xml.b.match?(WEB_PAGE) ? NOT_WEB_PAGES : "The answer is not JSON, and not a feed in whole, valid XML."
    end

    def all(path)
      limit @document.root.xpath("count(#{path})", NAMESPACES).to_i
      @document.root.xpath(path, NAMESPACES)
    end

    def rss_entry(item)
      description = child(item, "description") || item.at_xpath("./content:encoded", NAMESPACES)

      Entry.item(
        id: child(item, "guid")&.text || item.attribute_with_ns("about", NAMESPACES["rdf"])&.value,
        title: child(item, "title")&.text, link: child(item, "link")&.text,
        updated: (child(item, "pubDate") || item.at_xpath("./dc:date", NAMESPACES))&.text, summary: (Entry::Html.new(description.text) if description)
      )
    end

    def atom_entry(entry)
      links = children(entry, "link")
      link = links.find { it["rel"].in?([ nil, "alternate" ]) } || links.first

      Entry.item(
        id: child(entry, "id")&.text, title: atom_text(child(entry, "title")), link: link&.[]("href"),
        updated: (child(entry, "updated") || child(entry, "published"))&.text, summary: atom_text(child(entry, "summary") || child(entry, "content"))
      )
    end

    def atom_text(node)
      case node&.[]("type")
      when "html", "text/html" then Entry::Html.new(node.text)
      when "xhtml" then Entry::Html.new(node.inner_html)
      else node&.text
      end
    end

    # An extension of a feed can have an element with the same name, in a namespace of its own.
    def children(node, name)
      node.element_children.select { it.name == name && it.namespace&.href == node.namespace&.href }
    end

    def child(node, name)
      children(node, name).first
    end
end

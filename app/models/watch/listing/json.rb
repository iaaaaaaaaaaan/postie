# The objects of a list somewhere in JSON, or the entries of a JSON Feed: https://www.jsonfeed.org/version/1.1/
class Watch::Listing::Json < Watch::Listing
  FEED = "https://jsonfeed.org/version/"
  DEEPEST_LIST = 4
  NOT_JSON = "The answer begins like JSON, but it is not JSON in UTF-8."

  # JSON::Fragment keeps a number as it was sent, such as 10.00.
  def initialize(text, items_path, id_path)
    text = text.dup.force_encoding(Encoding::UTF_8)
    unreadable NOT_JSON unless text.valid_encoding?

    @json = JSON.parse(text.delete_prefix("\uFEFF"), allow_duplicate_key: true, max_nesting: JsonBody::DEEPEST, decimal_class: JSON::Fragment)
    @items_path, @id_path = items_path, id_path
  rescue JSON::NestingError
    unreadable "The answer has more than #{JsonBody::DEEPEST} levels inside each other, which is all that postie reads."
  rescue JSON::ParserError
    unreadable NOT_JSON
  end

  def paths?
    !feed?
  end

  private
    def read
      path = feed? ? "items" : @items_path
      list = dig(@json, path)
      unreadable "The answer has no list at #{path || "its top"}.#{lists_found}" unless list.is_a?(Array)
      unreadable "The list has items that are not objects with fields, so postie cannot tell them apart." unless list.all?(Hash)

      feed? ? entries(list) : objects(list)
    end

    def feed?
      @items_path.nil? && @json.is_a?(Hash) && @json["version"].to_s.start_with?(FEED)
    end

    def entries(list)
      list.map { |item|
        Entry.item(
          id: item["id"], title: item["title"], link: item["url"] || item["external_url"], updated: item["date_modified"] || item["date_published"],
          summary: item["summary"] || item["content_text"] || Entry::Html.new(item["content_html"].to_s)
        )
      }.uniq(&:id)
    end

    def objects(list)
      ids = list.map { |item| dig(item, @id_path) }
      without = ids.count { |id| !id.is_a?(Integer) && !(id.is_a?(String) && id.present?) }
      unreadable "#{without} of #{list.size} items have no id at #{@id_path}." if without.positive?
      unreadable "Some items have the same id at #{@id_path}, so postie cannot tell them apart." if ids.map(&:to_s).uniq.size < ids.size

      list.zip(ids).map { |item, id| Watch::Item.new(id.to_s) { item } }
    end

    def dig(json, path)
      path.to_s.split(".").reduce(json) { |value, key| value[key] if value.is_a?(Hash) }
    end

    # For a person who did not say where the list is, or said it wrong.
    def lists_found
      paths = paths_to_lists(@json).first(3)
      " There is one at #{paths.to_sentence(two_words_connector: " and at ", last_word_connector: ", and at ")}." if paths.any?
    end

    def paths_to_lists(json, path = [])
      return [] unless json.is_a?(Hash) && path.size < DEEPEST_LIST

      json.flat_map do |key, value|
        here = [ *path, key ]
        value.is_a?(Array) && value.any?(Hash) ? [ here.join(".") ].grep(Watch::PATH) : paths_to_lists(value, here)
      end
    end
end

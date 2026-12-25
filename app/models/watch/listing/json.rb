# The objects of a list somewhere in JSON, or the entries of a JSON Feed: https://www.jsonfeed.org/version/1.1/
class Watch::Listing::Json < Watch::Listing::Reader
  FEED = "https://jsonfeed.org/version/"
  FIELDS = %w[ id title url external_url date_modified date_published summary content_text content_html ]
  DEEPEST_LIST = 4
  PATH = /\A[\w$-]+(\.[\w$-]+)*\z/
  LONGEST_PATH = 200 # characters, because a note can have four of them, and has to fit in a cookie
  LONGEST_NUMBER = 1_000 # digits, because the time that Ruby takes for a number grows with their square
  LONG_NUMBER = /(?<!\d)\d{#{LONGEST_NUMBER + 1}}/
  STRING = /"(?:[^"\\]++|\\.)*+"/m
  NOT_JSON = "The answer begins like JSON, but it is not JSON in UTF-8."

  def initialize(text, items_path, id_path)
    @text, @items_path, @id_path = text.dup.force_encoding(Encoding::UTF_8), items_path, id_path
  end

  private
    def paths?
      !@json.nil? && !feed?
    end

    def read
      parse
      path = feed? ? "items" : @items_path
      list = dig(@json, path)
      no_list_at path unless list.is_a?(Array)
      limit list.size
      unreadable "The list has items that are not objects with fields, so postie cannot tell them apart." unless list.all?(Hash)

      feed? ? entries(list) : objects(list)
    end

    # JSON::Fragment keeps a number as it was sent, such as 10.00.
    def parse
      unreadable NOT_JSON unless @text.valid_encoding?
      unreadable "The answer has a number of more than #{with_commas LONGEST_NUMBER} digits, which is more than postie reads." if long_number?

      @json = JSON.parse(@text.delete_prefix("\uFEFF"), allow_duplicate_key: true, max_nesting: JsonBody::DEEPEST, decimal_class: JSON::Fragment)
    rescue JSON::NestingError
      unreadable "The answer has more than #{JsonBody::DEEPEST} levels inside each other, which is all that postie reads."
    rescue JSON::ParserError
      unreadable NOT_JSON
    end

    # An id or a key in a string can be as long as it likes.
    def long_number?
      @text.match?(LONG_NUMBER) && @text.gsub(STRING, "").match?(LONG_NUMBER)
    end

    def feed?
      @items_path.nil? && @json.is_a?(Hash) && @json["version"].to_s.start_with?(FEED)
    end

    def entries(list)
      list.map do |item|
        item = item.slice(*FIELDS).compact.transform_values { it.is_a?(String) ? it : JSON.generate(it) }

        Entry.item(
          id: item["id"], title: item["title"], link: item["url"] || item["external_url"], updated: item["date_modified"] || item["date_published"],
          summary: item["summary"] || item["content_text"] || Entry::Html.new(item["content_html"].to_s)
        )
      end
    end

    def objects(list)
      ids = list.map { |item| dig(item, @id_path) }
      without = ids.count { |id| !id.is_a?(Integer) && !(id.is_a?(String) && id.present?) }
      unreadable "#{without} of #{list.size} items have nothing in the field #{@id_path}, so postie cannot tell them apart. Give the path to a field that every item has." if without.positive?
      unreadable "Some items have the same value in the field #{@id_path}, so postie cannot tell them apart. Give the path to a field that is different in each item." if ids.map(&:to_s).uniq.size < ids.size

      list.zip(ids).map { |item, id| Watch::Item.new(id.to_s, JSON.generate(item)) }
    end

    def dig(json, path)
      path.to_s.split(".").reduce(json) { |value, key| value[key] if value.is_a?(Hash) }
    end

    # For a person who did not say where the list is, or said it wrong.
    def no_list_at(path)
      lists = paths_to_lists(@json).first(3)
      unreadable "The answer has no list at #{path || "its top"}.#{" There is one at #{lists.join(" and at ")}." if lists.any?}", lists:
    end

    def paths_to_lists(json, path = [])
      return [] unless json.is_a?(Hash) && path.size < DEEPEST_LIST

      json.flat_map do |key, value|
        next [] if key.include?(".") # because a path is names with dots between them

        here = [ *path, key ]
        value.is_a?(Array) && value.any?(Hash) ? [ here.join(".") ].select { it.size <= LONGEST_PATH && it.match?(PATH) } : paths_to_lists(value, here)
      end
    end
end

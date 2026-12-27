# The parts of a flow as postie keeps them.
module FlowPartsTestHelper
  private
    def words(text)
      { "t" => "text", "text" => text }
    end

    def value(path, *formats)
      { "path" => path, "fns" => formats }
    end

    def field(path, *formats)
      { "t" => "value", "value" => value(path, *formats) }
    end

    def mention(token)
      { "t" => "token", "token" => token }
    end

    def each_of(path, *parts, **options)
      { "t" => "each", "list" => value(path), "sep" => "\n", "parts" => parts, **options.stringify_keys }
    end

    def rule(path, check, right = nil)
      { "value" => value(path), "op" => check, "right" => right }.compact
    end

    def filter_step(id, *rules)
      { "id" => id, "type" => "filter", "match" => "all", "rules" => rules }
    end

    def send_step(id, *parts, field: "text")
      { "id" => id, "type" => "send", "fields" => { field => parts } }
    end

    def link_to_url(path)
      { "fn" => "link", "url" => value(path) }
    end
end

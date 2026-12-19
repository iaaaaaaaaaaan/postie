# What one answer of a watched URL lists: the entries of a feed, or the objects of a list in other JSON, the newest first.
#
# A stranger wrote the answer, and a few MB can keep a parser busy for minutes. No count of what is in it tells, so a process
# of its own reads it, with an end: Watch::Listing::Reader.
class Watch::Listing < Data.define(:items, :repeats, :sample, :asks_for_paths)
  TIME_LIMIT = 5 # seconds, to start the process and to read
  MAX_OUTPUT = 16.megabytes # of all items together, which postie holds at once

  # Ruby with only what the reader needs starts in about a tenth of a second.
  GEMS = %w[ json loofah activesupport ].tap do |gems|
    gems.each { |name| gems.concat(Gem.loaded_specs.fetch(name).runtime_dependencies.map(&:name) & Gem.loaded_specs.keys - gems) }
  end
  LIBRARIES = %w[ rubygems digest json strscan time loofah active_support active_support/core_ext/object/blank active_support/core_ext/object/inclusion active_support/core_ext/string/filters ]
  FILES = %w[ concerns/json_body watch/item watch/listing/entry watch/listing/entry/html watch/listing/reader watch/listing/feed watch/listing/json ]
  COMMAND = [
    { "GEM_HOME" => File::NULL, "GEM_PATH" => File::NULL }, # So a gem that is missing above is missing on every machine.
    RbConfig.ruby, "--disable-gems", "-EUTF-8", *GEMS.flat_map { Gem.loaded_specs.fetch(it).full_require_paths }.map { "-I#{it}" }, *LIBRARIES.map { "-r#{it}" },
    "-e", "class Watch; class Listing; end; end; ARGV.each { require it }; Watch::Listing::Reader.serve($stdin, $stdout)",
    *FILES.map { Rails.root.join("app/models", it).to_s }
  ]

  # Raises Watch::Unreadable.
  def self.of(body, items_path: nil, id_path: nil)
    output, fault = SeparateProcess.run(COMMAND, "#{JSON.generate({ items_path:, id_path: })}\n".b << body, deadline: TIME_LIMIT, max_output: MAX_OUTPUT)
    read = JSON.parse(output, symbolize_names: true) if output.end_with?("\n")

    case read
    in { items:, **rest } then new(items: items.map { |id, body| Watch::Item.new(id, body) }, **rest)
    in { problem:, asks_for_paths: } then unreadable problem, asks_for_paths:
    in { error: }
      Rails.logger.error "postie could not read an answer: #{error}"
      unreadable "postie could not read the answer, because of a fault of its own. The log of postie says which."
    in nil if fault == "time" then unreadable "postie could not read the answer within #{TIME_LIMIT} seconds. Watch a URL that lists less."
    in nil
      Rails.logger.error "postie could not read an answer: the process that reads it ended early (#{fault})"
      unreadable "The answer is too much for postie to read. Watch a URL that lists less."
    end
  end

  def self.unreadable(reason, **options)
    raise Watch::Unreadable.new(reason, status: 200, **options)
  end
  private_class_method :unreadable

  # What a person has to know about the items, or nil.
  def remark
    case repeats
    when 0 then nil
    when 1 then "1 entry has the id of another one, so postie leaves it out."
    else "#{repeats} entries have the id of another one, so postie leaves them out."
    end
  end
end

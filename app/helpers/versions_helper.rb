module VersionsHelper
  # What a person did to make this version of the one before it, which is nil for the oldest that postie keeps.
  def what_changed(version, older)
    return "saved it" if older.nil?

    mode, steps = version.transform["mode"], steps_of(version).size - steps_of(older).size

    if version.kind != older.kind then "moved it to #{title_of(version)}"
    elsif mode != older.transform["mode"] then "switched it to #{mode == "visual" ? "steps" : "JavaScript"}"
    elsif mode == "javascript" && version.transform["code"] != older.transform["code"] then "changed the code"
    elsif version.transform.except("thread") == older.transform.except("thread") then "changed what keeps a thread"
    elsif steps.positive? then "added #{steps == 1 ? "a step" : "#{steps} steps"}"
    elsif steps.negative? then "removed #{steps == -1 ? "a step" : "#{-steps} steps"}"
    else "changed the message"
    end
  end

  # The fields that a flow reads since this version, and those that it no longer reads.
  def fields_changed(version, older)
    return if older.nil? || [ version, older ].any? { it.transform["mode"] != "visual" }

    now, before = [ version, older ].map { |one| paths_in(one.transform).uniq }
    added, removed = [ now - before, before - now ].map { |paths| to_sentence(paths.first(3).map { tag.code(short_path(it)) }) if paths.any? }

    safe_join([ (safe_join [ "Added ", added, "." ] if added), (safe_join [ "Removed ", removed, "." ] if removed) ].compact, " ").presence
  end

  def title_of(version)
    Destination.find_kind(version.kind).title
  end

  # A path as the editor shows it.
  def short_path(path)
    path.sub(/\A(body|headers)\./, "").presence || "the item"
  end

  private
    def steps_of(version)
      each_hash(version.transform).select { it.key?("id") && it.key?("type") }
    end

    def paths_in(transform)
      each_hash(transform).filter_map { it["path"] }.reject(&:empty?)
    end

    def each_hash(value, &block)
      return enum_for(:each_hash, value) unless block

      yield value if value.is_a?(Hash)
      (value.is_a?(Hash) ? value.values : Array(value)).each { each_hash(it, &block) if it.is_a?(Enumerable) }
    end
end

module ChangesHelper
  PLACES = { "source" => "Sources", "destination" => "Destinations", "connection" => "Connections", "user" => "Users" }.freeze

  # To the log, with the changes of one kind of thing. Each page of the setup has it.
  def changes_button(kind, variant: :ghost)
    ui_button "Changes", href: changes_path(at: kind), variant:
  end

  def undo_button(change, says: "#{change.actor_name} #{change.did} #{change.subject_name}")
    ui_button "Undo", href: change_undo_path(change), method: :post, aria: { label: "Undo: #{says}" }
  end

  # Opens the dialog.
  def delete_button(**options)
    ui_button "Delete", variant: :ghost, **options, data: { action: "dialog#open" }
  end

  # In the line below the title of a thing: its last change, with the way to the others. Nil without one. A change of
  # something else, such as a connection of the thing, is said there and not here.
  def last_change_link(thing)
    change = Change.at(thing.change_place).newest_first.first
    return if change.nil?

    own = change.about?(thing)
    shows dom_id(thing, :change), *(dom_id(change.undoes) if change.undoes) if own
    names = Change::Names.new([ change ])
    done = change.done(by: change.undoes && names.author(change.undoes)) if own
    link_to safe_join([ done || "Last change", " ", time_ago(change.created_at), " by ", names.author(change) ]), changes_path(at: thing.change_place)
  end

  # All of a kind, or one thing of it. A thing that is gone stays in the list while the page shows it.
  def place_options(chosen)
    things = {
      "Sources" => Source.staying.by_name,
      "Destinations" => Destination.staying.by_name,
      "Connections" => Connection.staying.by_name,
      "Users" => User.by_name
    }
    groups = { "Everything of a kind" => PLACES.map { |kind, name| [ "All #{name.downcase}", kind ] }, **things.transform_values { |of_kind| of_kind.map { [ it.name, it.change_place ] } } }

    if chosen&.include?(":") && groups.values.flatten(1).none? { |_, place| place == chosen }
      type, id = chosen.split(":")
      groups["Deleted"] = [ [ Change.newest_first.find_by(subject_type: type.classify, subject_id: id)&.subject_name || "Deleted #{type}", chosen ] ]
    end

    grouped_options_for_select(groups, chosen)
  end

  # The name leads to where a person sees the thing, unless it is gone.
  def changed_thing(change, name)
    return name unless change.subject&.staying?

    case change.subject
    in Source => source then link_to name, source_path(source)
    in Destination => destination then link_to name, edit_destination_path(destination)
    in Connection => connection then link_to name, edit_connection_path(connection)
    in User then link_to name, users_path
    end
  end

  # What came or went, after its name: its kind, unless that is its name, and the domain that it is at.
  def kind_of_thing(change, name)
    whole_thing(change).filter_map { |aspect, side| side.text if aspect.kind? || side.place? }.excluding(name).join(" ").presence
  end

  # What the sentence of a change leaves open, each as a label and words. One alone needs no label where the sentence names it,
  # and no words where it only changed. An undo has none, because the change that it took back has its own line.
  def rest_of_change(change, name)
    return [] if change.undoes
    return rest_of_thing(change, name) unless change.updated?

    aspects = change.aspects.reject { it.switch? || (change.mentions?(it) && it.plain?(name)) }
    return aspects.map { [ it.label, change_in_words(it) || "changed" ] } unless aspects.one?

    aspect = aspects.sole
    [ [ (aspect.label unless change.mentions?(aspect) && !aspect.was.until?), change_in_words(aspect) ] ]
  end

  private
    # All that a new thing is, or all that a deleted one was.
    def whole_thing(change)
      change.updated? ? [] : change.aspects.map { [ it, change.created? ? it.is : it.was ] }
    end

    # What was taken back lost nothing.
    def rest_of_thing(change, name)
      return [] if change.undone_by

      along, own = whole_thing(change).partition { |aspect, _| aspect.name == "connections" }
      own = own.reject { |aspect, side| aspect.kind? || side.place? || side.mere? || side.value == "none" || (aspect.in_name? && name.include?(side.text)) }

      own.map { |aspect, side| [ aspect.label, side.text ] } + along.map { |_, side| [ "Went with it", side.text ] }
    end

    # Nil for a text that changed, because the log has neither the old one nor the new one. Of an address it has a part, which
    # can be the same for both.
    def change_in_words(aspect)
      was, is = aspect.was, aspect.is

      if aspect.set? then is.mere? ? "added" : side_words(is)
      elsif aspect.cleared? && was.mere? then "removed"
      elsif aspect.cleared? && was.until? then safe_join([ "had until ", until_time(Time.iso8601(was.text)) ])
      elsif was.mere? && is.mere? then nil
      elsif was.text == is.text then "changed, #{is.text}"
      else safe_join([ side_words(was), ui_icon(:arrow_right, label: "to"), side_words(is) ], " ")
      end
    end

    def side_words(side)
      side.until? ? safe_join([ "works until ", until_time(Time.iso8601(side.text)) ]) : side.text
    end
end

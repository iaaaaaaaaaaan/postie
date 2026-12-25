module ChangesHelper
  PLACES = { "source" => "Sources", "destination" => "Destinations", "connection" => "Connections", "user" => "Users" }.freeze
  MOST_COUNTED = 10_000

  # To the log, with the changes of one kind of thing. Each page of the setup has it.
  def changes_button(kind, variant: :ghost)
    ui_button "Changes", href: changes_path(at: kind), variant:
  end

  def undo_button(change)
    ui_button "Undo", href: change_undo_path(change), method: :post, aria: { label: "Undo: #{change.actor_name} #{change.did} #{change.subject_name}" }
  end

  # Opens the dialog. What is about to go has a way back instead, and its time is not given twice. The countdown gives the
  # button back once the deletion is taken back.
  def delete_button(thing, variant: :ghost, **options)
    ui_button "Delete", variant:, **options, **to_delete(thing)
  end

  def to_delete(thing, in_menu: false)
    going = Change.leaving.find_by(subject: thing)

    { disabled: going.present?, title: ("It is about to be deleted" if going), data: { action: menu_action("dialog#open", in_menu:), countdown_held: (change_deletion_path(going) if going) } }
  end

  # In the line below the title of a thing: its last change, with the way to the others. Nil without one, and where the page says
  # that the thing is about to go. A change of something else, such as a connection of the thing, is said there and not here.
  def last_change_link(thing)
    change = Change.newest_of([ thing ])[thing]
    return if change.nil? || change.takes?(thing)

    own = change.about?(thing)
    shows dom_id(thing, :change), *(dom_id(change.undoes) if change.undoes) if own
    link_to safe_join([ own ? change.done : "Last change", " ", time_ago(change.created_at), " by ", change.actor_name ]), changes_path(at: thing.change_place)
  end

  # All of a kind, or one thing of it. A thing that is gone stays in the list while the page shows it.
  def place_options(chosen)
    things = { "Sources" => Source.order(:name), "Destinations" => Destination.order(:name), "Connections" => Connection.eager_load(:source, :destination).order("sources.name", "destinations.name", :id), "Users" => User.order(:full_name, :email_address) }
    groups = { "Everything of a kind" => PLACES.map { |kind, name| [ "All #{name.downcase}", kind ] }, **things.transform_values { |of_kind| of_kind.map { [ it.name, it.change_place ] } } }

    if chosen&.include?(":") && groups.values.flatten(1).none? { |_, place| place == chosen }
      type, id = chosen.split(":")
      groups["Deleted"] = [ [ Change.newest_first.find_by(subject_type: type.classify, subject_id: id)&.subject_name || "Deleted #{type}", chosen ] ]
    end

    grouped_options_for_select(groups, chosen)
  end

  # Where a person sees the thing, unless it is gone.
  def changed_thing(change)
    case change.subject
    in nil then change.subject_name
    in Source => source then link_to change.subject_name, source_path(source)
    in Destination => destination then link_to change.subject_name, edit_destination_path(destination)
    in Connection => connection then link_to change.subject_name, edit_connection_path(connection)
    in User then link_to change.subject_name, users_path
    end
  end

  # What was, and what is since. Where the log has only a word, that can be the same for both.
  def aspect_words(change, aspect)
    if change.created? then side_words(aspect.is)
    elsif change.deleted? then side_words(aspect.was)
    elsif aspect.was.text == aspect.is.text then aspect.is.text == Change::Side::TYPED.text ? "changed" : "changed, #{aspect.is.text}"
    else safe_join([ tag.del(side_words(aspect.was)), ui_icon(:arrow_right, label: "to"), tag.ins(side_words(aspect.is)) ], " ")
    end
  end

  # As "Stripe is deleted in 30 s, with 2 connections and 14 events."
  def going_words(change)
    along = going_along(change.subject)

    safe_join([ change.subject.name, " is deleted ", countdown_to(change), (", with #{along}" if along), "." ])
  end

  # Counts down to a deletion, with what postie says of it each second.
  def countdown_to(change)
    left = [ (change.deletes_at - Time.current).ceil, 0 ].max

    tag.span(left.positive? ? "in #{left} s" : "any moment now", data: { controller: "countdown", countdown_seconds_value: left, countdown_url_value: change_deletion_path(change) })
  end

  private
    def side_words(side)
      side.until? ? safe_join([ "works until ", until_time(Time.iso8601(side.text)) ]) : side.text
    end

    def going_along(thing)
      counts =
        case thing
        in Source then { "connection" => thing.connections, "event" => thing.events }
        in Destination then { "connection" => thing.goes_along, "delivery" => Delivery.where(connection: Connection.where(destination: thing)) }
        in Connection then { "delivery" => Delivery.where(connection: thing) }
        end

      counts.filter_map { |name, things| how_many_go(name, things.limit(MOST_COUNTED + 1).count) }.to_sentence.presence
    end

    def how_many_go(name, count)
      if count > MOST_COUNTED then "more than #{number_with_delimiter MOST_COUNTED} #{name.pluralize}"
      elsif count.positive? then "#{number_with_delimiter count} #{name.pluralize(count)}"
      end
    end
end

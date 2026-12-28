module ChangesHelper
  # What a person calls a column whose own name does not say it.
  LABELS = {
    "token" => "URL",
    "transform" => "Message",
    "oidc_subject" => "SSO",
    "password_digest" => "Password",
    "alert_destination_id" => "Alerts go to"
  }

  # To the log, with the changes of one kind of thing. Each page of the setup has it.
  def changes_button(kind, variant: :ghost)
    ui_button "Changes", href: changes_path(at: kind), variant:
  end

  def undo_button(change)
    count = change.sent_by_undo
    text = count.zero? ? "Undo" : "Undo and send #{number_with_delimiter count}"

    path = change.project_id ? change_undo_path(change) : owner_change_undo_path(change)
    ui_button text, href: path, method: :post, aria: { label: "#{text}: #{change.sentence}" }
  end

  # Opens the dialog.
  def delete_button(**options)
    ui_button "Delete", variant: :ghost, **options, data: { action: "dialog#open" }
  end

  # In the line below the title of a thing: its last change or that of a connection, with the way to the others.
  def last_change_link(thing)
    change = Current.project.change_log.at(thing.change_place).newest_first.first
    return if change.nil?

    link_to safe_join([ "Last change ", time_ago(change.created_at), " by ", change.actor_name ]),
      changes_path(at: thing.change_place)
  end

  def author_options(chosen)
    options_for_select Current.project.change_log.distinct.order(:actor_name).pluck(:actor_name), chosen
  end

  # All of a kind, or one thing of it. A thing that is gone stays in the list while the page shows it.
  def place_options(chosen)
    things = {
      "Sources" => Current.project.sources.staying.by_name,
      "Destinations" => Current.project.destinations.staying.by_name,
      "Connections" => Current.project.connections.staying.by_name,
      "Users" => Current.project.users.by_name
    }
    places = things.transform_values { |of_kind| of_kind.map { |thing| [ thing.name, thing.change_place ] } }
    kinds = things.keys.map { |name| [ "All #{name.downcase}", name.singularize.downcase ] }
    groups = { "Everything of a kind" => kinds, **places, **deleted_place(chosen, places) }

    grouped_options_for_select(groups, chosen)
  end

  # The name leads to where a person sees the thing, unless it is gone.
  def changed_thing(change)
    thing = change.subject
    return change.subject_name unless thing&.staying?

    case thing
    when Source
      link_to change.subject_name, source_path(thing)
    when Project
      if Current.user.owner? || admin?
        link_to change.subject_name, edit_project_path(thing)
      else
        change.subject_name
      end
    when User
      thing.id.in?(ids_of_users_here) ? link_to(change.subject_name, users_path) : change.subject_name
    else
      link_to change.subject_name, edit_polymorphic_path(thing)
    end
  end

  # What the sentence of a change leaves open, each as a label and words. The one column that it names needs no label.
  def rest_of_change(change)
    along = change.details.fetch("connections", [])
    return [ [ "Also deleted", along.to_sentence ] ] if along.any?

    change.rest.map do |column, values|
      named = change.columns.one? && column == change.column_in_words

      [ (label_of(change, column) unless named), values ? values_in_words(change, column) : "changed" ]
    end
  end

  private
    def ids_of_users_here
      @ids_of_users_here ||= Current.project ? Current.project.users.ids : []
    end

    # A thing that this page is about can be gone.
    def deleted_place(chosen, places)
      return {} if chosen.nil? || chosen.exclude?(":") || places.values.flatten(1).any? { |_, place| place == chosen }

      type, id = chosen.split(":")
      name = Current.project.change_log.last_name_of(type.classify, id)
      { "Deleted" => [ [ name || "Deleted #{type}", chosen ] ] }
    end

    def label_of(change, column)
      LABELS.fetch(column) do
        thing = change.subject&.class || change.subject_type.constantize
        thing.human_attribute_name(column.delete_prefix("config."))
      end
    end

    def values_in_words(change, column)
      was, is = change.details.dig("names", column) || change.columns[column]
      arrow = ui_icon(:arrow_right, label: "to")

      safe_join([ value_in_words(column, was), arrow, value_in_words(column, is) ], " ")
    end

    def value_in_words(column, value)
      case column
      when "kind"
        Source::Kind.find(value)&.title || value || "none"
      when "signature_check"
        Source::Kind.find(value)&.signature_title || value || "none"
      else
        value
      end
    end
end

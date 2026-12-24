module ListsHelper
  # Above a list. An empty one has its button in the middle, so above it is only the way to what became of its things.
  def list_actions(kind, things, new_path)
    if things.any?
      safe_join([ changes_button(kind), ui_button("New #{kind}", href: new_path, icon: :plus) ])
    elsif Change.exists?(subject_type: kind.classify)
      changes_button(kind, variant: :secondary)
    end
  end

  # In the middle of an empty list. Until a first message went out, something else can come first.
  def first_of_list(kind, new_path)
    over = first_run.over?

    safe_join([
      (ui_button("See what comes first", href: root_path, variant: :primary) unless over),
      ui_button("New #{kind}", href: new_path, icon: :plus, variant: over ? :primary : :secondary)
    ].compact)
  end
end

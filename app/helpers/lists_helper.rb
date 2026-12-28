module ListsHelper
  # Beside the title of a list.
  def list_actions(kind)
    safe_join([ changes_button(kind), ui_button("New #{kind}", href: new_polymorphic_path(kind), icon: :plus) ])
  end

  # Under an empty list, the way to what became of its things.
  def earlier_ones(kind)
    if Current.project.change_log.exists?(subject_type: kind.classify)
      tag.p safe_join([ "Earlier ones are in ", link_to("Changes", changes_path(at: kind)), "." ])
    end
  end
end

module ProjectsHelper
  # While there is only one project, no page says the word, but where the owner can make a second.
  def many_projects?
    return @many_projects if defined? @many_projects

    @many_projects = Project.many?
  end

  # As in "Sources · Payments · Postie".
  def window_title
    safe_join [ content_for(:title), name_of_project_in_address, "Postie" ].compact, " · "
  end

  # For project.js.
  def project_meta_tag
    tag.meta name: "project", content: Current.project.id if project_in_address?
  end

  # The owner also gets to all of them, and an admin to the page of this one.
  def goes_between_projects?
    Current.user.owner? || admin? || projects_of_user.many?
  end

  def project_items
    items = projects_of_user.map { |project| project_item(project) }

    if Current.user.owner?
      [ *items, :line, { label: "All projects", href: projects_path }, { label: "All users", href: owner_users_path } ]
    elsif admin?
      [ *items, :line, { label: "Edit #{Current.project.name}", href: edit_project_path(Current.project) } ]
    else
      items
    end
  end

  def project_menu(project, membership)
    edit = { label: "Edit", href: edit_project_path(project) }
    items = [ edit, membership ? way_out(membership) : way_in(project) ]
    render "ui/menu", title: "Actions for #{project.name}", more: true, align: :end, items:
  end

  # Nil when it can be deleted.
  def why_not_deleted(project)
    sources = project.sources.staying.count
    destinations = project.destinations.staying.count

    if !many_projects?
      "#{project.name_was} is the only project, so it cannot be deleted."
    elsif sources.positive? || destinations.positive?
      things = [ things_to_delete(project, sources, "source"), things_to_delete(project, destinations, "destination") ]
      safe_join [ "To delete #{project.name_was}, first delete its ", to_sentence(things.compact), "." ]
    elsif !project.empty?
      "The last of what was in #{project.name_was} is being deleted. In a minute or two you can delete the project."
    end
  end

  private
    def way_in(project)
      {
        label: "Join",
        href: memberships_path(project_id: project),
        method: :post,
        hint: "You become an admin of it. Its change log says so.",
        aria: { label: "Join #{project.name}" }
      }
    end

    def way_out(membership)
      {
        label: "Leave",
        href: membership_path(membership),
        method: :delete,
        aria: { label: "Leave #{membership.project.name}" }
      }
    end

    def projects_of_user
      @projects_of_user ||= Current.user.projects.by_name.to_a
    end

    def name_of_project_in_address
      Current.project.name if project_in_address? && many_projects?
    end

    # On the page of an error, the address can have another one.
    def project_in_address?
      Current.project.present? && Current.project.to_param == request.path_parameters[:project_id]
    end

    def project_item(project)
      failed = failed_in_projects.fetch(project.id, 0)

      if project == Current.project
        { label: project.name, href: wire_path(project), aria: { current: true }, note: ui_icon(:check) }
      elsif failed.positive?
        words = tag.span("#{number_with_delimiter failed} failed", class: "project-failed")
        { label: project.name, href: wire_path(project), note: words }
      else
        { label: project.name, href: wire_path(project) }
      end
    end

    def failed_in_projects
      @failed_in_projects ||= Delivery.failed.staying.joins(:connection)
        .where(connections: { project_id: projects_of_user }).group("connections.project_id").count
    end

    # Only somebody who is in the project gets to them.
    def things_to_delete(project, count, kind)
      return if count.zero?

      words = pluralize(count, kind)
      inside = projects_of_user.include?(project)
      inside ? link_to(words, polymorphic_path(kind.pluralize.to_sym, project_id: project)) : words
    end
end

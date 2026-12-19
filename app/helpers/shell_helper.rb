module ShellHelper
  # The places of postie, in the order of the navigation. The ones with foot: true are at its end. A short name has at
  # most 8 letters, so that all of them fit side by side on a phone.
  def places
    [
      { label: "The wire", short: "Wire", href: root_path, icon: :wire, current: controller_path.in?(%w[ wire events ]), live: wire_now },
      { label: "Connections", short: "Connect", href: connections_path, icon: :connections, current: at?(connections_path), **connections_now },
      { label: "Destinations", short: "Targets", href: destinations_path, icon: :destinations, current: at?(destinations_path), live: how_many(Destination) },
      { label: "Sources", href: sources_path, icon: :sources, current: at?(sources_path), **sources_now },
      { label: "Users", href: users_path, icon: :users, current: at?(users_path), live: pluralize(User.active.count, "person", plural: "people") },
      { label: "Your account", short: "Account", href: account_path, icon: :person, current: at?(account_path), live: Current.user.email_address, foot: true }
    ]
  end

  def troubles
    @troubles ||= Wire::Trouble.all
  end

  # The watches whose URL postie cannot read.
  def failing_watches
    @failing_watches ||= Watch.failing.includes(:source).order(:id).to_a
  end

  # The connections in trouble and the URLs that postie cannot read, as the navigation lists them.
  def needs
    connections = troubles.first(3).map do |trouble|
      { label: trouble.connection.name, href: event_path(trouble.event_id), count: trouble_count(trouble), **WireHelper::HEALTHS.fetch(trouble.health).slice(:tone, :icon) }
    end
    watches = failing_watches.first(3).map { |watch| { label: watch.name, href: source_path(watch.source), count: "unreadable", tone: :danger, icon: :x_circle } }

    (connections + watches).first(3)
  end

  private
    def at?(path)
      request.path.start_with?(path)
    end

    def wire_now
      count = Event.where(created_at: 1.hour.ago..).count

      count.positive? ? "#{number_with_delimiter count} in the last hour" : "Quiet this hour"
    end

    def connections_now
      total = Connection.count
      failing = troubles.count { it.failed.positive? }

      if failing.positive?
        { live: "#{failing} of #{total} failing", tone: :danger }
      elsif troubles.any?
        { live: "#{troubles.size} of #{total} retrying", tone: :warning }
      else
        { live: total.positive? ? "#{pluralize(total, "connection")}, no trouble" : "No connection yet" }
      end
    end

    def how_many(model)
      count = model.count
      name = model.model_name.human.downcase

      count.positive? ? pluralize(count, name) : "No #{name} yet"
    end

    def sources_now
      return { live: "#{failing_watches.size} of #{Source.count} unreadable", tone: :danger } if failing_watches.any?

      idle = Source.where.missing(:connections).limit(2).pluck(:name)

      live = case idle.size
      when 0 then how_many(Source)
      when 1 then "#{idle.first} goes nowhere yet"
      else "Some go nowhere yet"
      end
      { live: }
    end
end

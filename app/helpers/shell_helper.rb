module ShellHelper
  # The places of postie, in the order of the navigation. The ones with foot: true are at its end. A short name has at
  # most 8 letters, so that all of them fit side by side on a phone.
  def places
    [
      { label: "The wire", short: "Wire", href: root_path, icon: :wire, current: controller_path.in?(%w[ wire events resends ]), live: wire_now },
      { label: "Connections", short: "Connect", href: connections_path, icon: :connections, current: at?(connections_path), **connections_now },
      { label: "Destinations", short: "Targets", href: destinations_path, icon: :destinations, current: at?(destinations_path), live: how_many(Destination) },
      { label: "Sources", href: sources_path, icon: :sources, current: at?(sources_path), **sources_now },
      { label: "Users", href: users_path, icon: :users, current: at?(users_path), live: pluralize(User.active.count, "person", plural: "people") },
      { label: "Your account", short: "Account", href: account_path, icon: :person, current: at?(account_path), live: Current.user.full_name || Current.user.email_address, foot: true }
    ]
  end

  # Read together with the problems, or a delivery that fails while a page is made would be in one part of it alone.
  def troubles
    @troubles ||= Wire::Trouble.all.tap { problems }
  end

  def problems
    @problems ||= Wire::Problem.all
  end

  # The watches whose URL postie cannot read.
  def failing_watches
    @failing_watches ||= Watch.failing.includes(:source).order(:id).to_a
  end

  def changed_shapes
    @changed_shapes ||= Wire::ChangedShape.all
  end

  # What needs a person most, or nil.
  def alarm
    failed, retrying, lost = troubles.sum(&:failed), troubles.sum(&:retrying), changed_shapes.sum { it.unsettled.size }

    if failed.positive?
      { count: failed, word: "failed", href: root_path(attention: 1, anchor: "events"), tone: :danger, icon: :x_circle }
    elsif retrying.positive?
      { count: retrying, word: "retrying", href: root_path(attention: 1, anchor: "events"), tone: :warning, icon: :refresh }
    elsif lost.positive?
      { count: lost, word: "#{"field".pluralize(lost)} gone", href: root_path, tone: :warning, icon: :alert }
    end
  end

  # What a person can repair, as the navigation lists it: the card on the wire that says how, the URLs that postie cannot read,
  # and then the connections whose messages read fields that are gone.
  def needs
    causes = problems.reject { it.state == :going }.first(3).map do |problem|
      { label: problem_place(problem), href: root_path(anchor: dom_id(problem.cause)), count: problem_count(problem), **CausesHelper::LOOKS.fetch(problem.state) }
    end
    watches = failing_watches.first(3).map { |watch| { label: watch.name, href: source_path(watch.source), count: "unreadable", tone: :danger, icon: :x_circle } }
    missing = lost_by_connection.except(*troubles.map(&:connection)).first(3).map do |connection, lost|
      { label: connection.name, href: edit_connection_path(connection), count: gone_count(lost), tone: :warning, icon: :alert }
    end

    [ *causes, *watches, *missing ].first(3)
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
      elsif (retrying = retrying_connections.count).positive?
        { live: "#{retrying} of #{total} retrying", tone: :warning }
      elsif lost_by_connection.any?
        { live: "#{lost_by_connection.size} of #{total} missing a field", tone: :warning }
      elsif (paused = Connection.paused.count).positive?
        { live: "#{paused} of #{total} paused" }
      else
        { live: total.positive? ? "#{pluralize(total, "connection")}, no trouble" : "No connection yet" }
      end
    end

    def lost_by_connection
      @lost_by_connection ||= changed_shapes.flat_map(&:unsettled).group_by(&:connection)
    end

    def gone_count(lost)
      "#{pluralize lost.size, "field"} gone"
    end

    # One whose destination is down is retrying as well, also while nothing of it waits.
    def retrying_connections
      Connection.where(id: troubles.map { it.connection.id }).or(Connection.where(paused_at: nil, destination: Destination.down))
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

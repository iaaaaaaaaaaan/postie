module ShellHelper
  # The places of postie, in the order of the navigation. The ones with foot: true are at its end. A short name has at
  # most 8 letters, so that all of them fit side by side on a phone.
  def places
    [
      { label: "The wire", short: "Wire", href: root_path, icon: :wire, current: controller_path.in?(%w[ wire events resends ]), live: wire_now },
      { label: "Connections", short: "Connect", href: connections_path, icon: :connections, current: at?(connections_path), live: connections_now },
      { label: "Destinations", short: "Targets", href: destinations_path, icon: :destinations, current: at?(destinations_path), live: how_many(Destination) },
      { label: "Sources", href: sources_path, icon: :sources, current: at?(sources_path), live: sources_now },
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
    @failing_watches ||= Watch.failing.includes(:source).order(:id).select(&:source)
  end

  def changed_shapes
    @changed_shapes ||= Wire::ChangedShape.all
  end

  # What needs a person, a row each on the wire. The wire asks first, with what else it shows there, and then the navigation
  # counts these same ones.
  def needs(healths: nil, **others)
    @needs ||= Wire::Needs.new(problems:, watches: failing_watches, healths: healths || Wire::Health.needy(troubles), shapes: changed_shapes, **others)
  end

  ALARMS = {
    failed: { tone: :danger, icon: :x_circle }, unreadable: { tone: :danger, icon: :x_circle },
    retrying: { tone: :warning, icon: :refresh }, down: { tone: :warning, icon: :refresh }, gone: { tone: :warning, icon: :alert }
  }.freeze

  # What needs a person most, or nil. The navigation says it on top and nowhere else, and it leads to the first row of the
  # wire, which says what to do.
  def alarm
    return @alarm if defined? @alarm

    kind, count = needs.counts.find { |_, count| count.positive? }
    @alarm = { count:, word: (kind == :gone ? "#{"field".pluralize(count)} gone" : kind), href: root_path(anchor: "needs"), **ALARMS.fetch(kind) } if kind
  end

  private
    def at?(path)
      request.path.start_with?(path)
    end

    def wire_now
      count = Event.where(created_at: 1.hour.ago..).count

      count.positive? ? "#{number_with_delimiter count} in the last hour" : "Quiet this hour"
    end

    # What is in trouble stands on top, and only here that nothing is.
    def connections_now
      total, paused = Connection.count, Connection.paused.count
      connections = pluralize(total, "connection")

      if total.zero? then "No connection yet"
      elsif alarm then connections
      elsif paused.positive? then "#{paused} of #{total} paused"
      else "#{connections}, no trouble"
      end
    end

    def lost_by_connection
      @lost_by_connection ||= changed_shapes.flat_map(&:unsettled).group_by(&:connection)
    end

    def gone_count(lost)
      "#{pluralize lost.size, "field"} gone"
    end

    def how_many(model)
      count = model.count
      name = model.model_name.human.downcase

      count.positive? ? pluralize(count, name) : "No #{name} yet"
    end

    def sources_now
      idle = Source.where.missing(:connections).limit(2).pluck(:name)

      case idle.size
      when 0 then how_many(Source)
      when 1 then "#{idle.first} goes nowhere yet"
      else "Some go nowhere yet"
      end
    end
end

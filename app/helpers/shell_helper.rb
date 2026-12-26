module ShellHelper
  # The places of postie, in the order of the navigation. The ones with foot: true are at its end. A short name has at
  # most 8 letters, so that all of them fit side by side on a phone.
  def places
    [
      { label: "The wire", short: "Wire", href: root_path, icon: :wire, current: controller_path.in?(%w[ wire events resends ]) },
      { label: "Connections", short: "Connect", href: connections_path, icon: :connections, current: at?(connections_path), live: paused_now },
      { label: "Destinations", short: "Targets", href: destinations_path, icon: :destinations, current: at?(destinations_path) },
      { label: "Sources", href: sources_path, icon: :sources, current: at?(sources_path) },
      { label: "Users", href: users_path, icon: :users, current: at?(users_path) },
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

  def changed_shapes
    @changed_shapes ||= Wire::ChangedShape.all
  end

  # What needs a person, a row each on the wire. The wire asks first, with what else it shows there, and then the navigation
  # counts these same ones.
  def needs(healths: nil, **others)
    @needs ||= Wire::Needs.new(problems:, healths: healths || Wire::Health.needy(troubles), shapes: changed_shapes, **others)
  end

  ALARMS = {
    failed: { tone: :danger, icon: :x_circle },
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

    # The alarm says nothing of a pause, because a person chose it.
    def paused_now
      paused = Connection.paused.count
      "#{paused} of #{Connection.count} paused" if paused.positive?
    end

    def lost_by_connection
      @lost_by_connection ||= changed_shapes.flat_map(&:unsettled).group_by(&:connection)
    end

    def gone_count(lost)
      "#{pluralize lost.size, "field"} gone"
    end
end

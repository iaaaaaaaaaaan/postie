module ShellHelper
  # The places of postie, in the order of the navigation. The ones with foot: true are at its end. A short name has at
  # most 8 letters, so that all of them fit side by side on a phone.
  def places
    if Current.project
      [ *places_of_project, account_place ]
    else
      [ account_place ]
    end
  end

  def places_of_project
    [
      { label: "The wire", short: "Wire", href: wire_path, icon: :wire, current: on_wire? },
      { label: "Connections", short: "Connect", href: connections_path, icon: :connections, current: at?(connections_path), live: paused_now },
      { label: "Destinations", short: "Targets", href: destinations_path, icon: :destinations, current: at?(destinations_path) },
      { label: "Sources", href: sources_path, icon: :sources, current: at?(sources_path) },
      { label: "Users", href: users_path, icon: :users, current: at?(users_path), live: waiting_now }
    ]
  end

  def account_place
    {
      label: "Your account",
      short: "Account",
      href: account_path,
      icon: :person,
      current: at?(account_path),
      live: Current.user.full_name || Current.user.email_address,
      foot: true
    }
  end

  # Read together with the problems, or a delivery that fails while a page is made would be in one part of it alone.
  def troubles
    @troubles ||= Wire::Trouble.all(Current.project).tap { problems }
  end

  def problems
    @problems ||= Wire::Problem.all(Current.project)
  end

  def lost_fields
    @lost_fields ||= Wire::LostFields.all(Current.project)
  end

  def standstill
    return @standstill if defined? @standstill

    @standstill = Wire::Standstill.of(Current.project)
  end

  # What needs a person, a row each on the wire. The wire asks first, with what else it shows there, and then the navigation
  # counts these same ones.
  def needs(healths: nil, **others)
    @needs ||= begin
      healths ||= Wire::Health.needy(Current.project, troubles)
      Wire::Needs.new(standstill:, problems:, healths:, lost_fields:, **others)
    end
  end

  ALARMS = {
    waiting: { tone: :danger, icon: :x_circle },
    failed: { tone: :danger, icon: :x_circle },
    retrying: { tone: :warning, icon: :refresh }, down: { tone: :warning, icon: :refresh }, gone: { tone: :warning, icon: :alert }
  }.freeze

  # What needs a person most, or nil. The navigation says it on top and nowhere else, and it leads to the first row of the
  # wire, which says what to do.
  def alarm
    return @alarm if defined? @alarm
    return @alarm = nil unless Current.project

    kind, count = needs.counts.find { |_, count| count.positive? }
    word = kind == :gone ? "#{"field".pluralize(count)} gone" : kind
    @alarm = { count:, word:, href: wire_path(anchor: "needs"), **ALARMS.fetch(kind) } if kind
  end

  private
    def on_wire?
      request.path.chomp("/") == wire_path || at?("#{wire_path}/events") || at?(resends_path)
    end

    def at?(path)
      request.path.start_with?(path)
    end

    # The alarm says nothing of a pause, because a person chose it.
    def paused_now
      connections = Current.project.connections.staying
      paused = connections.paused.count
      "#{paused} of #{connections.count} paused" if paused.positive?
    end

    # Only an admin can do something about it.
    def waiting_now
      count = admin? ? User.waiting.count : 0
      "#{count} waiting" if count.positive?
    end

    def gone_count(lost)
      "#{pluralize lost.fields.size, "field"} gone"
    end
end

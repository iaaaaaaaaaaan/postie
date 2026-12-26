# The lost fields of one connection. postie does not read the message for them but runs it, for an event as it came and for
# the same event in its other shape: with the fields that it lost, or for an older one without them. What differs is what
# the message misses, and a message is whole again only when nothing does.
class Shape::Losses
  PATIENCE = 5 # events that take the message too long. Each costs a second, and a judge has other connections to look at.
  COMPARED = 10 # events of each topic

  def initialize(connection, judge)
    @connection, @judge, @source_id = connection, judge, connection.source_id
    @transform, @kind = connection.transform, connection.destination.kind
    @text = JSON.generate(@transform)
    @lost = connection.lost_fields.index_by(&:path)
    @back, @unknown = [], 0
  end

  def topics = @lost.values.flat_map(&:topics).uniq

  # Cheap, since most fields that a sender stops sending are not in any message.
  def read?(path, text = @text)
    path.split(".").drop(1).all? { it == "*" || text.include?(it) }
  end

  # Forgets the fields that the events have again.
  def forget
    @lost.delete_if do |path, lost|
      lost.topics = lost.topics.reject { @judge.back?(it, path) }
      lost.topics.empty? && @back << lost
    end
  end

  # Takes pairs of an event and the fields that it lacks, { path: Shape::Gone }.
  def add(lacking)
    cases = lacking.filter_map do |one, gone|
      paths = gone.keys.select { read?(it) }
      [ one, lost_by(one) ] if paths.any? { @lost[it].nil? || @lost[it].counting? }
    end
    @seen ||= cases.any?

    missed(cases).each { |one, found| found.each { |path, how| lose(one, path, how).count(one, sent: one.event.created_at >= written_at) } }
  end

  # An event that lacks a field can tell something new. So can any event after a correction that was not enough.
  def review
    look if @seen || @lost.each_value.any?(&:half_fixed?)
  end

  # A person who saves the message at the same moment waits for this, or this waits for them. The message that stays
  # decides.
  def save
    changed = @lost.values.select(&:changed?)
    return if changed.empty? && @back.empty?

    @connection.with_lock("FOR NO KEY UPDATE") do
      next if @connection.source_id != @source_id

      @back.each(&:destroy!)
      changed.each(&:save!)
      @connection.check_lost_fields if @connection.transform != @transform
    end
  end

  # After a save. What postie knew of the message before says nothing about this one.
  def review!
    look or @lost.each_value { |lost| lost.stand(:unknown); lost.fix = {} }
    @lost.each_value(&:save!)
  end

  private
    # What the message does now for the events without its fields, and what postie offers. Returns whether it can tell.
    def look
      return if @lost.empty?

      unknown = @unknown
      found = missed(samples.filter_map { |one, _, old| [ one, lost_by(one) ] unless old })
      return if @unknown > unknown || @unknown >= PATIENCE

      found.each { |one, missed| missed.each { |path, how| lose(one, path, how) } }
      rest = @lost.except(*found.flat_map { |_, missed| missed.keys }).values
      now = found.any? ? :settled : standing if corrected?
      rest.each { it.stand(now) } if now
      offer
      found.any? || now
    end

    # ---------- what the message misses ----------

    # The fields that this event lacks and that the message can read, with the id of the last event that had something in
    # them, { path: id }. postie remembers what the message misses for longer than the shape does.
    def lost_by(one, text = @text)
      remembered = @lost.values.select { it.topics.include?(one.topic) && one.fields.lack?(it.path) }.to_h { [ it.path, it.last_had_id ] }

      { **remembered, **@judge.lost_by(one).transform_values { it.field.last } }.select { |path, _| read?(path, text) }
    end

    # Takes pairs of an event and its lost fields, and gives those of which the message misses any, as { path: how }.
    def missed(cases)
      return [] if cases.empty? || @unknown >= PATIENCE

      found = Transform.missed(@transform, cases.map { |one, lost| [ one.envelope, values(lost), @judge.moves(one.topic).slice(*lost.keys) ] }, @kind)
      @unknown += found.count(nil)
      cases.zip(found).filter_map { |(one, _), missed| [ one, missed ] if missed.present? }
    end

    def lose(one, path, how)
      @lost[path] ||= @judge.gone(one.topic)[path].field.then { @connection.lost_fields.build(path:, version:, since: Time.zone.at(it.since_at), last_had_id: it.last) }
      @lost[path].tap { it.miss(one, how) }
    end

    def values(lost)
      @judge.last_values(lost).compact
    end

    # When this message was saved. What went out before that is the work of another.
    def written_at
      @written_at ||= @connection.versions.first&.created_at || @connection.updated_at
    end

    # ---------- this message next to another ----------

    # How a message that misses none of the fields does for the events without them, next to the one that missed them. That
    # a message no longer reads a field does not make it whole.
    def standing
      @standing ||= begin
        now = compare(@transform, earlier, samples)
        outcomes = now.zip(samples).filter_map { |outcome, (_, _, old)| outcome[:now] if outcome && !old }

        if now.any?(nil) || outcomes.empty? then nil
        elsif now.any? { it[:now] == "error" && it[:before] != "error" } then :failing
        elsif outcomes.exclude?("send") then :silent
        elsif now.any? { it[:blank] } then :blank
        else :settled
        end
      end
    end

    def version
      @version ||= @connection.versions.find { it.transform == @transform && it.kind == @kind }
    end

    # The message that missed the first of the fields, or the oldest that postie still has.
    def earlier
      @earlier ||= @lost.values.filter_map(&:version).min_by(&:id) || @connection.versions.last
    end

    def corrected?
      earlier && (earlier.transform != @transform || earlier.kind != @kind)
    end

    # A fix reads all the fields from their new places, and postie offers it only when the message then does for each of
    # the events what it did for the same event in its old shape, and sends any.
    def offer
      missed = @lost.values.select(&:missed?)
      fix = moves.select { |path, _| read?(path) }
      fix = {} unless missed.any? && missed.all? { fix.key?(it.path) } && whole_with?(fix)

      @lost.each_value { it.assign_attributes(moved_to: moves[it.path], fix: it.missed? ? fix : {}) }
    end

    # Next to the message as it is, or to the one that missed the first field, since a person can have fixed half of it.
    def whole_with?(fix)
      after = Transform.move(@transform, fix)
      [ { kind: @kind, transform: @transform }, ({ kind: earlier.kind, transform: earlier.transform } if corrected?) ].compact.any? { keeps?(after, it) }
    end

    def keeps?(after, before)
      [ samples, delivered ].any? do |cases|
        outcomes = compare(after, before, cases)
        return false unless outcomes.all? { it && (it[:same] || it.values_at(:now, :before) == %w[ error error ]) }

        outcomes.zip(cases).any? { |outcome, (_, lost, _)| outcome[:now] == "send" && lost.any? }
      end
    end

    # Where the fields went, as far as the topics that know it agree.
    def moves
      @all_moves ||= topics.map { @judge.moves(it) }.reduce({}) { |all, some| all.merge(some) { |_, one, other| one if one == other } }.compact
    end

    def compare(transform, other, cases)
      Transform.compare(transform, { kind: other[:kind], transform: other[:transform] }, cases.map { |one, lost, old| [ one.envelope, old, values(lost), moves.slice(*lost.keys) ] }, @kind)
    end

    # Some events, each with its lost fields and whether it still has them. One has no other shape when its topic lost no
    # field, or when it came while a field was in a third place. There, a message has to do what the other does.
    def samples
      @samples ||= cases_of(@judge.samples + @judge.placed(@lost.values.flat_map(&:latest)))
    end

    def delivered
      cases_of(@judge.placed(Delivery.delivered.where(connection: @connection).order(created_at: :desc).limit(COMPARED).pluck(:event_id)))
    end

    def cases_of(events)
      text = "#{@text}#{earlier&.transform&.then { JSON.generate(it) }}"
      cases = events.uniq { it.event.id }.sort_by { it.event.id }.map do |one|
        if (lost = lost_by(one, text)).any?
          places = moves.values_at(*lost.keys).compact
          next places.empty? || places.any? { one.fields.include?(it) } ? [ one, lost, false ] : [ one, {}, true ]
        end

        [ one, @judge.gone(one.topic).transform_values { it.field.last }.select { |path, _| read?(path, text) && one.fields.include?(path) }, true ]
      end

      cases.group_by { |one, _, old| [ one.topic, old ] }.flat_map { |_, some| some.last(COMPARED) }
    end
end

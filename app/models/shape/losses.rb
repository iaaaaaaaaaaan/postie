# The lost fields of one connection, while a Shape::Judge goes through the events of its source.
class Shape::Losses
  PATIENCE = 5 # events that take the code too long. Each costs a second, and a judge has other connections to look at.

  def initialize(connection, judge)
    @connection, @judge, @source_id = connection, judge, connection.source_id
    @transform, @kind = connection.transform, connection.destination.kind
    @written_at = connection.versions.first&.created_at || connection.updated_at
    @text = JSON.generate(@transform)
    @lost = connection.lost_fields.index_by(&:path)
    @returned, @unknown = [], 0
  end

  # Forgets each field for which the block, given its path and its topics, says that it is back.
  def forget
    @lost.delete_if { |path, lost| yield(path, lost.topics) && @returned << lost }
  end

  # Takes pairs of an event and the fields that it lacks, { path: Shape::Judge::Gone }.
  def add(lacking)
    missed(lacking).each do |one, gone, found|
      first = gone.slice(*found.keys).except(*@lost.keys)
      first.each { |path, left| @lost[path] = @connection.lost_fields.build(path:, since: left.since_at, last_had_id: left.last) }
      found.each { |path, read_as| count(one, path, read_as) }
      look_back(one, first, gone) if first.any?
    end
  end

  # A person who saves the message at the same moment waits for this, or this waits for them. The message that stays
  # decides.
  def save
    changed = @lost.values.select(&:changed?)
    return if changed.empty? && @returned.empty?

    @connection.with_lock("FOR NO KEY UPDATE") do
      next if @connection.source_id != @source_id

      @returned.select(&:persisted?).each(&:destroy!)
      changed.each(&:save!)
      @connection.check_lost_fields if @connection.transform != @transform
    end
  end

  private
    def count(one, path, read_as)
      @lost[path].add one, read_as, sent: one.event.created_at >= @written_at
    end

    # Which of these fields the message goes without, for each event that it misses any in.
    def missed(lacking)
      cases = lacking.select { |_, gone| gone.any? { |path, _| read?(path) } }
      return [] if cases.empty? || @unknown >= PATIENCE

      found = check(@transform, cases.map { |one, gone| [ one, gone.select { |path, _| read?(path) } ] })
      @unknown += found.count(nil)
      cases.zip(found).filter_map { |(one, gone), missed| [ one, gone, missed ] if missed.present? }
    end

    def check(transform, cases)
      Transform.missed(transform, cases.map { |one, gone| [ one.envelope, values(gone) ] }, @kind)
    end

    # Cheap, since most fields that a sender stops sending are not in any message.
    def read?(path)
      (@lost[path].nil? || @lost[path].counting?) && path.split(".").drop(1).all? { it == "*" || @text.include?(it) }
    end

    def values(gone)
      @judge.last_values(gone.transform_values(&:last))
    end

    # Once, when the first event shows that the message misses these fields. Where one of them went shows best next to all
    # the fields that are gone.
    def look_back(one, first, gone)
      moves = Shape::Move.all(gone, values(gone), one.fields).slice(*first.keys)
      moves.each { |path, moved_to| @lost[path].moved_to = moved_to } if moves.any? && whole?(one, first.slice(*moves.keys), moves)

      @judge.earlier(one, first) do |lacking|
        missed(lacking).each { |other, _, found| found.each { |path, read_as| count(other, path, read_as) } }
      end
    end

    # Whether the message misses nothing when it reads the fields from their new places. postie cannot change all code.
    def whole?(one, gone, moves)
      moved = Transform.move(@transform, moves)

      moved != @transform && !Transform.run(moved, one.envelope, @kind).is_a?(Transform::Failed) && check(moved, [ [ one, gone ] ]) == [ {} ]
    end
end

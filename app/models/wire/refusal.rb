# A source with requests that postie refused and still keeps.
class Wire::Refusal < Data.define(:newest, :count, :passing)
  def self.all
    facts = RefusedRequest.kept.group(:source_id).pluck(Arel.sql("max(id)"), Arel.sql("count(*)"), Arel.sql("count(*) FILTER (WHERE passes)"))
      .to_h { |id, *counts| [ id, counts ] }

    RefusedRequest.without_bodies.includes(:source).newest_first.where(id: facts.keys).select(&:source).map { new(it, *facts[it.id]) }
  end
end

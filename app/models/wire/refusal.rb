# A source with requests that postie refused.
class Wire::Refusal < Data.define(:newest, :count, :passing)
  class << self
    def all(project)
      among(RefusedRequest.where(source: project.sources))
    end

    # Nil without one.
    def of(source) = among(source.refused_requests).first

    private
      def among(refused_requests)
        facts = refused_requests.group(:source_id).pluck(Arel.sql("max(id)"), Arel.sql("count(*)"), Arel.sql("count(*) FILTER (WHERE passes)"))
          .to_h { |id, *counts| [ id, counts ] }

        RefusedRequest.without_bodies.includes(:source).newest_first.where(id: facts.keys).select { it.source&.staying? }.map { new(it, *facts[it.id]) }
      end
  end
end

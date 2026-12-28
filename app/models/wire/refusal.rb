# A source with requests that postie refused.
class Wire::Refusal < Data.define(:newest, :count, :passing, :unchecked)
  class << self
    def all(project)
      among(RefusedRequest.where(source: project.sources))
    end

    # Nil without one.
    def of(source) = among(source.refused_requests).first

    private
      def among(refused_requests)
        counts = refused_requests.group(:source_id).pluck(Arel.sql("max(id)"), Arel.sql("count(*)")).to_h
        passing = refused_requests.passing.group(:source_id).count
        unchecked = refused_requests.unchecked.group(:source_id).count

        newest = RefusedRequest.without_bodies.includes(:source).newest_first.where(id: counts.keys)
        newest.select { it.source&.staying? }.map do |request|
          of_source = [ passing, unchecked ].map { |found| found.fetch(request.source_id, 0) }
          new(request, counts[request.id], *of_source)
        end
      end
  end

  def can_come_in?
    passing > unchecked
  end
end

class Connection < ApplicationRecord
  include Deletable, History, ReadsFields, Recorded

  belongs_to :source
  belongs_to :destination

  # Code can have a key in it, so the log has no transform.
  records_changes shows: %i[ source_id destination_id ], hides: %i[ transform ]

  validate :transform_runs, if: :destination
  validate :ends_stay

  def name
    "#{source.name} to #{destination.name}"
  end

  def starter
    Transform.starter(destination.kind)
  end

  def transform=(transform)
    super(Transform.parse(transform))
  end

  def goes_with = [ self, source, destination ]

  # A connection goes with either end.
  def self.staying = super.where(source: Source.staying, destination: Destination.staying)

  # Reads all ids, which is one query for a whole page of changes.
  def why_not_back(name, side)
    ends = { "source_id" => Source, "destination_id" => Destination }[name]

    "#{side.text} is deleted." if ends && ends.ids.exclude?(side.value)
  end

  # Also at the ends that it had before it moved.
  def change_places
    ends = [ attributes, @setup_before || {} ].flat_map { [ "source:#{it["source_id"]}", "destination:#{it["destination_id"]}" ] if it.any? }

    [ change_place, *ends.compact.uniq ]
  end

  private
    def words_for(name, value)
      case name
      when "source_id" then Source.find_by(id: value)&.name || "a deleted source"
      when "destination_id" then Destination.find_by(id: value)&.name || "a deleted destination"
      else super
      end
    end

    # The deletion named what goes with it, and a person waits for no more than that to go.
    def ends_stay
      { source_id: source, destination_id: destination }.each do |name, thing|
        errors.add(name, "is about to be deleted. Take that back first.") if thing && attribute_changed?(name.to_s) && thing.going?
      end
    end

    def transform_runs
      error = Transform.validate(transform, destination.kind)
      errors.add(:transform, "is invalid. #{error}") if error
    end
end

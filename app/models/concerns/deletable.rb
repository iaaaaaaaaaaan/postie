# A person has a short time to take a deletion back. Until it is over, the record is there and works as before, so nothing
# is lost, whatever comes in meanwhile. Then it goes for good, with all that belongs to it.
module Deletable
  extend ActiveSupport::Concern

  TIME_TO_TAKE_BACK = 30.seconds

  class_methods do
    # What is not about to go. Nothing new should count on the rest.
    def staying
      where.not(id: Change.leaving.where(subject_type: polymorphic_name).select(:subject_id))
    end

    # What a deletion takes is gone for everybody when its time is over, though it takes a while until all of it is.
    def working
      where.not(id: Change.due.where(subject_type: polymorphic_name).select(:subject_id))
    end
  end

  # Gives the change that a person takes back. A second press gives no more time.
  def delete_later
    with_lock do
      Change.leaving.find_by(subject: self) || announce_deletion(at: TIME_TO_TAKE_BACK.from_now)
    end
  end

  # What goes with it, and what there can be much of.
  def belongings
    []
  end

  def going?
    Change.leaving.exists?(subject: self)
  end
end

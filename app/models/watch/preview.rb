# What postie finds at the URL of a watch that a person has not saved.
class Watch::Preview
  attr_reader :watch, :listing, :problem

  def initialize(watch)
    @watch = watch
    read if @possible = watch.valid?
  end

  def possible?
    @possible
  end

  # Whether a person has to say where the items are, or did.
  def paths?
    watch.paths? || (listing || problem)&.asks_for_paths
  end

  # The paths of the lists that the answer has, when it has none where postie looked.
  def lists
    problem ? problem.lists : []
  end

  # Whether a person can save it now. A list that postie found is to be seen first, unless they said that it is elsewhere.
  def saves?
    possible? && (lists.none? || watch.items_path?)
  end

  # The items that become events with the next look, or nil when that is a first one.
  def fresh
    watch.unseen(listing.items) unless watch.looked_at.nil? || watch.lists_something_else?
  end

  private
    def read
      @listing = watch.listing
    rescue Watch::Unreadable => problem
      @problem = problem
    end
end

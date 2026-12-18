# What postie finds at the URL of a watch that a person has not saved.
class Watch::Preview
  attr_reader :watch, :items, :problem

  def initialize(watch)
    @watch = watch
    read if @possible = watch.valid?
  end

  def possible?
    @possible
  end

  # Whether a person has to say where the items are, or did.
  def paths?
    @paths || watch.paths?
  end

  # The items that become events with the next look, or nil when that is a first one.
  def fresh
    watch.unseen(items) unless watch.looked_at.nil? || watch.lists_something_else?
  end

  private
    def read
      listing = watch.listing
      @paths = listing.paths?
      @items = listing.items
    rescue Watch::Unreadable => problem
      @problem = problem
    end
end

# A person who does not see that a form went through sends it again: after Back, or after a reload that came before the
# answer. The same is there by then, so they go on with that, as if the second time had been the first.
module MadeOnce
  # Saves this, unless its twin is there already. Returns the one of the two that is there now, or nil, with errors.
  def save_once
    return unless valid?

    transaction do
      # Two transactions never write at the same time, so one that comes at the same moment finds this one.
      twin || tap { save!(validate: false) }
    end
  end
end

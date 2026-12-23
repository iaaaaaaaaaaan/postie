# A person who does not see that a form went through sends it again: after Back, or after a reload that came before the
# answer. The same is there by then, so they go on with that, as if the second time had been the first.
module MadeOnce
  # Saves this, unless its twin is there already. Returns the one of the two that is there now, or nil, with errors.
  def save_once
    return unless valid?

    transaction do
      # One that comes at the same moment waits here, and then it finds this one.
      self.class.lease_connection.execute self.class.sanitize_sql([ "SELECT pg_advisory_xact_lock(hashtextextended(?, 0))", self.class.table_name ])
      twin || tap { save!(validate: false) }
    end
  end
end

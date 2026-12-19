# A person who replaces a URL or a secret says how long the old one works.
module KeepsOldCredentials
  private
    def keep
      Source::Rotation::KEEPS.fetch(params.expect(:keep)) { raise ActionController::BadRequest }
    end

    def old_one_works
      keep ? "The old one works for #{keep.inspect} more." : "The old one stopped working."
    end
end

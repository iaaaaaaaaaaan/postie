class Source::GithubEvent::Push < Source::GithubEvent
  MOST_COMMITS = 2048 # GitHub lists no more of a push.

  # A release comes with the push of its tag, so a person has to tell the two pushes apart.
  def outcome
    if @fields["deleted"] == true
      "deleted"
    elsif tag?
      "tag"
    else
      super
    end
  end

  def sentence
    if outcome == "deleted"
      deleted
    elsif tag?
      "#{sender} pushed the tag #{ref_name}"
    elsif new_branch?
      "#{sender} created the branch #{ref_name}"
    else
      with_detail pushed, message
    end
  end

  def page
    if outcome == "deleted"
      nil
    elsif commits.one?
      text("head_commit", "url")
    else
      text("compare")
    end
  end

  private
    def tag?
      ref.start_with?("refs/tags/")
    end

    def ref
      text("ref").to_s
    end

    def ref_name
      ref.sub(%r{\Arefs/(heads|tags)/}, "")
    end

    def deleted
      if tag?
        "#{sender} deleted the tag #{ref_name}"
      else
        "#{sender} deleted the branch #{ref_name}"
      end
    end

    def new_branch?
      @fields["created"] == true && commits.empty?
    end

    def commits
      Array.wrap(@fields["commits"])
    end

    def pushed
      verb = @fields["forced"] == true ? "force-pushed" : "pushed"
      [ sender, verb, how_many, where_to ].compact.join(" ")
    end

    def how_many
      if commits.size == MOST_COMMITS
        "at least #{MOST_COMMITS} commits"
      elsif commits.many?
        "#{commits.size} commits"
      end
    end

    def where_to
      "to #{ref_name}" if ref_name.present?
    end

    def message
      first_line text("head_commit", "message")
    end
end

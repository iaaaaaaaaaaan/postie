class Source::GithubEvent::IssueComment < Source::GithubEvent
  FOR_BOTS = /<!--.*?-->/m

  def sentence
    if outcome == "created"
      with_detail commented, own_words
    else
      super
    end
  end

  private
    def commented
      number = text("issue", "number")

      if number
        "#{sender} commented on ##{number}"
      else
        "#{sender} commented"
      end
    end

    def own_words
      lines = text("comment", "body").to_s.gsub(FOR_BOTS, "").lines.map(&:strip)
      lines.find { |line| line.present? && !quoted?(line) }
    end

    def quoted?(line)
      line.start_with?(">")
    end
end

# Writes what stands in the fields of the page into a flow. Each field has the id of the step, the case or the list that
# it belongs to, and a page can still have fields of one that is gone.
class Flow::Edits
  KIND_CHECKS = [ "is", "is not", "is one of" ]

  def initialize(flow, fields, source:)
    @flow = flow
    @fields = fields
    @source = source
  end

  def write
    each_of("matches") { |owner, match| owner["match"] = match }
    each_of("labels") { |one, label| one["label"] = label }
    each_of("rules") { |owner, rules| write_rules(owner, rules) }
    each_of("texts") { |step, json| @flow.write_text(step, MessageText.read(JSON.parse(json))) }
    write_lists
  end

  private
    def each_of(name)
      @fields.fetch(name, {}).each do |id, value|
        owner = @flow.find(id)
        yield owner, value if owner
      end
    end

    def write_rules(owner, rules)
      rules.each do |index, fields|
        hash = owner["rules"][index.to_i]
        write_rule(hash, fields) if hash
      end
    end

    def write_rule(hash, fields)
      hash["value"] = JSON.parse(fields["pill"])["value"] if fields["pill"]
      rule = Flow::Rule.new(hash)
      rule.write(check: fields["check"], words: fields["words"])
      hash["right"] = with_known_kinds(hash["right"]) if rule.path == "event.kind" && KIND_CHECKS.include?(rule.check)
    end

    def with_known_kinds(right)
      if right.is_a?(Array)
        right.map { |words| kinds.find(words) }
      else
        kinds.find(right)
      end
    end

    def kinds
      @kinds ||= Flow::KindFinder.new(@source)
    end

    def write_lists
      lists = @flow.sends.flat_map { |step| @flow.text_of(step).lists }
      lists.each do |pill|
        fields = @fields.dig("lists", pill.part["id"])
        write_list(pill, fields) if fields
      end
    end

    def write_list(pill, fields)
      text = MessageText.read(JSON.parse(fields["text"]))
      pill.part.update("parts" => text.about_items_of(pill.path).parts, "sep" => fields["sep"])
      pill.part.delete("most")
      pill.part["most"] = fields["most"].to_i if fields["most"].present?
    end
end

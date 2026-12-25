# What a page of the log calls the people in it. The log keeps the address behind each full name, because two people can have
# one name and a person can pick their own. The page leaves it out for as long as one person alone has the name, as it is read.
class Change::Names
  ADDRESS = / \([^()\s]+@[^()\s]+\)\z/
  UNSEEN = /[[:space:]\p{Cf}]/
  PROGRAMS = [ Change::POSTIE, "Okta", "SCIM" ] # Nobody passes for one, also where it changed nothing.

  def initialize(changes)
    signed = (changes + changes.filter_map(&:undoes)).map { [ it.actor_id, it.actor_name ] }
    about = changes.select { it.subject_type == "User" }.map { [ it.subject_id, it.subject_name ] }

    @owners = [ *PROGRAMS.map { [ nil, it ] }, *User.all.map { [ it.id, it.name ] }, *signed, *about ]
      .group_by { |id, name| as_read(short(id, name)) }.transform_values { |those| those.map { |id, name| id || name }.uniq.size }
  end

  def author(change) = name(change.actor_id, change.actor_name)
  def subject(change) = change.subject_type == "User" ? name(change.subject_id, change.subject_name) : change.subject_name

  private
    def name(id, name)
      short(id, name).then { @owners[as_read(it)] == 1 ? it : name }
    end

    # A program has no id, and its name no address. One that looks like an address could be that of somebody else.
    def short(id, name)
      alone = name.sub(ADDRESS, "") if id
      alone.nil? || alone.include?("@") ? name : alone
    end

    def as_read(name) = name.unicode_normalize(:nfkc).gsub(UNSEEN, "").downcase
end

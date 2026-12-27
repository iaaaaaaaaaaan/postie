# Whom a message to a chat can call: its calls, such as @here, each with what it does, and anybody by the ID that they
# have there.
class Destination::Mentions
  attr_reader :calls, :whose, :id, :rule, :where

  def initialize(calls:, whose:, id:, format:, rule:, where:)
    @calls = calls
    @whose = whose
    @id = id
    @format = format
    @rule = rule
    @where = where
  end

  def call?(token)
    calls.key?(token) || id?(token)
  end

  def id?(token)
    token.match?(@format)
  end

  # As a person types them.
  def names
    calls.keys.map { |call| "@#{call}" }
  end
end

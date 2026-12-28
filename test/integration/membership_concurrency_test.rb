require "test_helper"
require "test_helpers/lock_test_helper"

class MembershipConcurrencyTest < ActiveSupport::TestCase
  include LockTestHelper

  self.use_transactional_tests = false

  setup { @payments = Project.create!(name: "Payments") }
  teardown { @payments.destroy! }

  {
    "take each other's rights" => ->(membership) { membership.update(admin: false) },
    "remove each other" => ->(membership) { membership.destroy }
  }.each do |what, press|
    test "one admin stays when two #{what} at the same moment" do
      memberships = users(:two, :no_password).map { |user| @payments.memberships.create!(user:, admin: true) }

      went = at_once(2) { |i| press.call(memberships[i]) }

      assert_equal 1, went.count(&:itself)
      assert_equal 1, @payments.admins.count
    end
  end
end

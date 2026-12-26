require "test_helper"

class Destination::FaultTest < ActiveSupport::TestCase
  {
    "Http" => [ [ 401, "", :credential ], [ 403, "", :credential ], [ 407, "", :credential ], [ 400, "", :message ], [ 413, "", :message ], [ 422, "", :message ], [ 404, "", :setup ], [ 410, "", :setup ], [ 302, "", :setup ], [ nil, nil, :setup ] ],
    "Slack" => [ [ 404, "no_service", :setup ], [ 400, "invalid_blocks", :message ], [ 403, "invalid_token", :credential ], *%w[ action_prohibited posting_to_general_channel_denied team_disabled ].map { [ 403, it, :setup ] }, *%w[ channel_not_found user_not_found ].map { [ 400, it, :setup ] } ],
    "Discord" => [ [ 400, '{"code":220001}', :setup ], [ 400, '{"code":50035}', :message ], [ 404, '{"code":10015}', :setup ] ],
    "Mail" => [ [ 535, "", :credential ], [ 530, "", :credential ], [ 552, "", :message ], [ 550, "", :setup ] ]
  }.each do |kind, answers|
    answers.each do |code, body, reason|
      test "#{kind} answers #{code.inspect} #{body}, so a person looks at the #{reason}" do
        assert_equal reason, Destination.const_get(kind).new.fault_in(Attempt.new(response_code: code, response_body: body))
      end
    end
  end
end

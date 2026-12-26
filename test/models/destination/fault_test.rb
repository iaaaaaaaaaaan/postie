require "test_helper"

class Destination::FaultTest < ActiveSupport::TestCase
  aws = ->(type) { { "__type" => "com.amazonaws.sqs##{type}" }.to_json }
  s3 = ->(code) { "<Error><Code>#{code}</Code></Error>" }

  {
    "Http" => [ [ 401, "", :credential ], [ 403, "", :credential ], [ 407, "", :credential ], [ 400, "", :message ], [ 413, "", :message ], [ 422, "", :message ], [ 404, "", :setup ], [ 410, "", :setup ], [ 302, "", :setup ], [ nil, nil, :setup ] ],
    "Slack" => [ [ 404, "no_service", :setup ], [ 400, "invalid_blocks", :message ], [ 403, "invalid_token", :credential ], [ 403, "action_prohibited", :setup ], [ 400, "channel_not_found", :setup ] ],
    "Discord" => [ [ 400, '{"code":220001}', :setup ], [ 400, '{"code":50035}', :message ], [ 404, '{"code":10015}', :setup ] ],
    "GoogleChat" => [ [ 403, "{}", :setup ], [ 401, "{}", :credential ], [ 400, "{}", :message ] ],
    "Telegram" => [ [ 401, "{}", :credential ], [ 404, "{}", :credential ], [ 403, "{}", :setup ], [ 400, '{"description":"Bad Request: chat not found"}', :setup ], [ 400, '{"parameters":{"migrate_to_chat_id":-100}}', :setup ], [ 400, '{"description":"Bad Request: message is too long"}', :message ] ],
    "Matrix" => [ [ 403, "{}", :setup ], [ 401, "{}", :credential ], [ 413, "{}", :message ] ],
    "Mattermost" => [ [ 403, "{}", :setup ], [ 404, "{}", :setup ], [ 400, "{}", :message ] ],
    "GithubIssues" => [ [ 401, "{}", :credential ], [ 403, '{"message":"Repository was archived so is read-only."}', :setup ], [ 403, '{"message":"Resource not accessible"}', :credential ], [ 404, "{}", :setup ], [ 422, "{}", :message ] ],
    "Linear" => [ [ 401, "{}", :credential ], [ 200, '{"errors":[{"message":"Title too long"}]}', :message ] ],
    "Sqs" => [ [ 403, aws["AccessDeniedException"], :credential ], [ 400, aws["QueueDoesNotExist"], :setup ], [ 400, aws["InvalidMessageContents"], :message ] ],
    "S3" => [ [ 403, s3["AccessDenied"], :credential ], [ 403, s3["SignatureDoesNotMatch"], :credential ], [ 404, s3["NoSuchBucket"], :setup ], [ 400, s3["AuthorizationHeaderMalformed"], :setup ], [ 412, s3["PreconditionFailed"], :message ] ],
    "Mail" => [ [ 535, "", :credential ], [ 530, "", :credential ], [ 552, "", :message ], [ 550, "", :setup ] ]
  }.each do |kind, answers|
    answers.each do |code, body, reason|
      test "#{kind} answers #{code.inspect} #{body}, so a person looks at the #{reason}" do
        assert_equal reason, Destination.const_get(kind).new.fault_in(Attempt.new(response_code: code, response_body: body))
      end
    end
  end
end

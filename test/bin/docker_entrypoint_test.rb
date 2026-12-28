require "test_helper"
require "open3"

class DockerEntrypointTest < ActiveSupport::TestCase
  setup do
    @directory = Dir.mktmpdir
    write_command "rails", "exit $RAILS_ANSWERS"
    write_command "thrust"
  end

  teardown { FileUtils.remove_entry @directory }

  test "the database is ready and the seeds have run before the server starts" do
    assert_equal [ "rails db:prepare db:seed", "thrust ./bin/rails server" ], start("0")
  end

  test "the server does not start when the seeds stop" do
    assert_equal [ "rails db:prepare db:seed" ], start("1")
  end

  private
    # A stand-in that says how it was called.
    def write_command(name, ending = "")
      path = "#{@directory}/bin/#{name}"
      FileUtils.mkdir_p File.dirname(path)
      File.write path, "#!/bin/sh\necho #{name} \"$@\"\n#{ending}\n"
      File.chmod 0o755, path
    end

    def start(answer)
      entrypoint = Rails.root.join("bin/docker-entrypoint").to_s
      server = %w[ ./bin/thrust ./bin/rails server ]
      output, = Open3.capture2e({ "RAILS_ANSWERS" => answer }, entrypoint, *server, chdir: @directory)
      output.lines(chomp: true)
    end
end

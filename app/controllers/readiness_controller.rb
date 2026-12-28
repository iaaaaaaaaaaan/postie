class ReadinessController < ActionController::Base
  def show
    fault = Readiness.fault

    if fault
      render plain: "#{fault}\n", status: :service_unavailable
    else
      render plain: "postie is ready.\n"
    end
  end
end

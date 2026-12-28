class HomeController < ApplicationController
  def show
    redirect_to Current.project ? wire_path : projects_path
  end
end

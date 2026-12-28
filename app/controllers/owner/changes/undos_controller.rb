class Owner::Changes::UndosController < ::Changes::UndosController
  include OwnerOnly

  private
    def change_log
      Change.where(project: nil)
    end

    def page_of_log
      owner_changes_path
    end
end

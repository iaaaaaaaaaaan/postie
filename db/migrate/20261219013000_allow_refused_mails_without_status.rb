# A mail gets no answer from postie.
class AllowRefusedMailsWithoutStatus < ActiveRecord::Migration[8.1]
  def change
    change_column_null :refused_requests, :status, true
  end
end

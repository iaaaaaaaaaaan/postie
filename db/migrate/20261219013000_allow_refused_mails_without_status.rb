# A mail gets no answer from postie. On the way back, one that was refused has what its mail server got.
class AllowRefusedMailsWithoutStatus < ActiveRecord::Migration[8.1]
  def change
    change_column_null :refused_requests, :status, true, 200
  end
end

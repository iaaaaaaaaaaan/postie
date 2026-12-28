class AddAwsAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :sources, :aws_account, :string
    add_column :retired_credentials, :aws_account, :string
  end
end

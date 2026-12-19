class Sources::SigningSecretsController < ApplicationController
  include KeepsOldCredentials

  before_action :set_source

  # postie makes the secret.
  def create
    if @source.remake_signing_secret(keep:)
      redirect_to @source, status: :see_other, notice: "Made a new secret. #{old_one_works}"
    else
      redirect_to @source, status: :see_other, alert: "postie did not make the secret of this source."
    end
  end

  # The sender made the secret.
  def update
    had_one = @source.signing_secret.present?

    if @source.paste_signing_secret(params.expect(source: [ :signing_secret ])[:signing_secret], keep: (keep if had_one))
      redirect_to @source, status: :see_other, notice: saved_notice(had_one)
    else
      redirect_to @source, status: :see_other, alert: @source.errors.full_messages.first
    end
  end

  private
    def set_source
      @source = Source.find(params[:source_id])
    end

    def saved_notice(had_one)
      if !@source.saved_change_to_signing_secret?
        "postie has this secret already."
      elsif had_one
        "Saved the secret. #{old_one_works}"
      else
        "Saved the secret."
      end
    end
end

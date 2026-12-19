class MailboxesController < ApplicationController
  def new
    @source = Source.new
  end

  def create
    @source = Source.new(kind: Source::Kind::MAIL.key, **params.expect(source: [ :name ]))

    if @source.save
      redirect_to @source, notice: "Created #{@source.name}."
    else
      render :new, status: :unprocessable_content
    end
  end
end

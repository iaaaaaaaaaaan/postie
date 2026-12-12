class Connection < ApplicationRecord
  belongs_to :source
  belongs_to :destination

  validates :template, presence: true
  validate :template_has_no_error, if: -> { destination && template.present? }

  def name
    "#{source.name} to #{destination.name}"
  end

  private
    def template_has_no_error
      error = destination.template_error(template)
      errors.add(:template, "is invalid. #{error}") if error
    end
end

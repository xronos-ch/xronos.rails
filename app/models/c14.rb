# frozen_string_literal: true

##
# c14 class
#
# Represents radiocarbon dates.
#
# == Schema Information
#
# Table name: c14s
# Database name: primary
#
#  id                    :bigint           not null, primary key
#  bp                    :integer
#  cal_bp                :integer
#  cal_std               :integer
#  carbon_nitrogen_ratio :float
#  carbon_proportion     :float
#  delta_15n             :float
#  delta_c13             :float
#  delta_c13_std         :float
#  lab_identifier        :string
#  method                :string
#  std                   :integer
#  created_at            :datetime         not null
#  updated_at            :datetime         not null
#  c14_lab_id            :bigint
#  sample_id             :bigint
#
# Indexes
#
#  index_c14s_on_c14_lab_id                               (c14_lab_id)
#  index_c14s_on_lab_identifier                           (lab_identifier)
#  index_c14s_on_lab_identifier_sample_id_and_created_at  (lab_identifier,sample_id,created_at)
#  index_c14s_on_method                                   (method)
#  index_c14s_on_sample_id                                (sample_id)
#

class C14 < Chron
  include Citable

  exact_duplicates_on :lab_identifier,
                      :sample_id,
                      bp: :nil_matches_nil,
                      std: :nil_matches_nil,
                      method: :nil_matches_nil,
                      delta_15n: :nil_matches_nil,
                      delta_c13: :nil_matches_nil,
                      delta_c13_std: :nil_matches_nil

  potential_duplicates_on :lab_identifier, :bp, :std

  belongs_to :c14_lab, optional: true
  accepts_nested_attributes_for :sample, reject_if: :all_blank

  validates :bp, :std, presence: true
  validates :carbon_proportion, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 }, allow_nil: true

  composed_of :lab_id, mapping: %w[lab_identifier], allow_nil: true

  include HasIssues
  @issues = %i[missing_c14_age very_old_c14 missing_c14_error
               missing_d13c missing_d13c_error missing_c14_method
               missing_c14_lab_id invalid_lab_id missing_c14_lab potential_duplicate]

  include Linkable
  linkable_to :opencontext

  snapshot_peripherals :citations, :linked_resources

  include PgSearch::Model
  pg_search_scope :search,
                  against: :lab_identifier,
                  using: { tsearch: { prefix: true } } # match partial words
  multisearchable against: :lab_identifier, unless: :superseded_in_database?

  LIBBY_MEAN_LIFE = 8033.0

  def self.label
    'radiocarbon date'
  end

  def self.icon
    'icons/c14.svg'
  end

  def self.calibrations_for(dates)
    keys_by_date = dates.to_h do |date|
      [date, [date.bp, date.std, date.site.default_c14_curve.to_s]]
    end
    return {} if keys_by_date.empty?

    calibrations = Calibration.where(
      [:c14_age, :c14_error, :c14_curve] => keys_by_date.values.uniq
    ).index_by do |calibration|
      [calibration.c14_age, calibration.c14_error, calibration.c14_curve]
    end

    keys_by_date.to_h do |date, key|
      calibration = calibrations.fetch(key) do
        calibrations[key] = date.calibration(curve: key.last)
      end
      [date, calibration]
    end
  end

  def label
    lab_id
  end

  def uncal_age
    return if bp.blank? && std.blank?

    "#{bp}±#{std} BP"
  end

  def calibration(curve: site.default_c14_curve)
    @calibrations ||= {}
    @calibrations[[bp, std, curve.to_s]] ||= Calibration.find_or_create_by(
      c14_age: bp, c14_error: std, c14_curve: curve
    )
  end

  def f14c
    return nil if bp.blank?

    Math.exp(-bp.to_f / LIBBY_MEAN_LIFE)
  end

  def f14c_error
    return nil if bp.blank? || std.blank?

    f14c * std.to_f / LIBBY_MEAN_LIFE
  end

  # Issues

  scope :potential_duplicate, -> {
    fields = C14.potential_duplicates_attrs
    duplicate_keys = C14.default_scoped.where.not(lab_identifier: [nil, ''])
                        .group(*fields).having('COUNT(*) > 1').select(*fields)
    where('(c14s.lab_identifier, c14s.bp, c14s.std) IN (?)', duplicate_keys)
  }

  def potential_duplicate_key
    return if lab_identifier.blank? || bp.nil? || std.nil?

    [lab_identifier, bp, std]
  end

  def potential_duplicate?
    potential_duplicate_key.present? && is_potential_duplicate?
  end

  scope :missing_c14_age, -> { where(bp: nil) }
  def missing_c14_age?
    bp.blank?
  end

  scope :very_old_c14, -> { where('bp > 50000') }
  def very_old_c14?
    return nil if bp.blank?

    bp > 50_000
  end

  scope :missing_c14_error, -> { where(std: nil) }
  def missing_c14_error?
    std.blank?
  end

  scope :missing_d13c, -> { where(delta_c13: nil) }
  def missing_d13c?
    delta_c13.blank?
  end

  scope :missing_d13c_error, -> { where(delta_c13_std: nil) }
  def missing_d13c_error?
    delta_c13_std.blank?
  end

  scope :missing_c14_method, -> { where(method: nil) }
  def missing_c14_method?
    method.blank?
  end

  scope :missing_c14_lab_id, -> { where(lab_identifier: nil) }
  def missing_c14_lab_id?
    lab_identifier.blank?
  end

  scope :invalid_lab_id, -> { where('lab_identifier !~* ?', LabId::PATTERN) }
  def invalid_lab_id?
    return false if lab_id.blank?

    lab_id.invalid?
  end

  scope :missing_c14_lab, -> { where(c14_lab_id: nil) }
  def missing_c14_lab?
    c14_lab_id.blank?
  end

  private

  def citation_title
    lab_id.to_s.presence || "C14 record ##{id}"
  end
end

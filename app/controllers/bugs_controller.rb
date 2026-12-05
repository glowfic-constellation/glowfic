# frozen_string_literal: true
class BugsController < ApplicationController
  # Each report emails the maintainers. An icon upload that fails reports once, so a handful an hour is plenty; more
  # than that from one account is a loop or abuse, and is dropped rather than mailed.
  MAX_REPORTS_PER_HOUR = 5
  # what's kept of each response field: enough to diagnose, not a whole HTML error page per email
  MAX_FIELD_LENGTH = 2_000

  before_action :login_required
  rate_limit to: MAX_REPORTS_PER_HOUR, within: 1.hour, by: -> { current_user.id }, with: -> { head :too_many_requests }

  def create
    exception = Icon::UploadError.new
    data = {
      response_status: params[:response_status],
      response_body: params[:response_body],
      response_text: params[:response_text],
      file_name: params[:file_name],
      file_type: params[:file_type],
    }.transform_values { |value| value.to_s.truncate(MAX_FIELD_LENGTH) }
    data[:user_id] = current_user.id
    ExceptionNotifier.notify_exception(exception, data: data)
    render json: {}
  end
end

class Admin::AnalyticsController < Admin::BaseController
  def index
    authorize Trip, :analytics?
    @trip = Trip.active.find(params[:trip_id]) if params[:trip_id].present?
    @dashboard = Analytics::Dashboard.new(days: params[:days], trip: @trip)
  end
end

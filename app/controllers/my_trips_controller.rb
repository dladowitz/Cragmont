class MyTripsController < ApplicationController
  before_action :require_login

  def index
    @trip_history_rows = UserTripHistory.for_user(current_user)
  end

  def coordinated
    @coordinated_trips = current_user.coordinated_trips.order(start_date: :asc, name: :asc).load
    raise ActiveRecord::RecordNotFound if @coordinated_trips.empty?
  end
end

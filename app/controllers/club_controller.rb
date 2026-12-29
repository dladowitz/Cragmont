class ClubController < ApplicationController
  def about; end

  def membership; end

  def history; end

  def join_the_list; end

  def join_whatsapp
    return unless user_signed_in?

    settings = SiteSetting.current
    @invite_url = settings.whatsapp_invite_url
    @subgroup_links = settings.whatsapp_subgroup_links
  end

  def whatsapp_qr
    return head :not_found unless user_signed_in?

    settings = SiteSetting.current
    return head :not_found unless settings.whatsapp_invite_url

    send_data settings.whatsapp_qr.download, type: "image/png", disposition: :inline
  end

  def trip_reports
    @reports = TripReport.public_reports
  end
end

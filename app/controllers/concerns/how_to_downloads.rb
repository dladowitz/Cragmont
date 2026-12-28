module HowToDownloads
  extend ActiveSupport::Concern

  included do
    rescue_from HowToImage::StorageError do
      no_store
      head :service_unavailable
    end
  end

  def download
    document = HowToPdf.new(@how_to, mobile: params[:device] == "mobile" && @how_to.mobile_version?)
    no_store
    send_data document.render, filename: document.filename, type: "application/pdf", disposition: "attachment"
  end
end

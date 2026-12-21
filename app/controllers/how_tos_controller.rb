class HowTosController < ApplicationController
  include HowToDownloads

  before_action :load_article, only: %i[show image download]

  def index
    @how_tos = HowTo.published_public.search(params[:q].to_s)
    render partial: "results" if request.xhr?
  end

  def show
  end

  def image
    image = @how_to.images.select(:id).find(params[:image_id])
    raise ActiveRecord::RecordNotFound unless @content.fetch("steps").any? { |step| step["image_id"] == image.id }

    no_store
    send_data image.image_bytes, type: "image/png", disposition: "inline"
  end

  private

  def load_article
    @how_to = HowTo.published_public.find(params[:id])
    @content = @how_to.content
  end
end

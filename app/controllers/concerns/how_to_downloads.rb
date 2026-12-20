module HowToDownloads
  def download
    document = HowToPdf.new(@how_to)
    no_store
    send_data document.render, filename: document.filename, type: "application/pdf", disposition: "attachment"
  end
end

class DatabaseStorageMailer < ApplicationMailer
  helper Admin::MemoryHelper

  def warning(user, storage)
    @storage = storage
    @percent = storage.percent.round(2) == 75 ? "just over 75%" : "#{storage.percent.round(2)}%"
    @storage_url = admin_memory_url(anchor: "storage")
    mail to: user.email, subject: "Cragmont database storage is above 75% (#{Rails.env})"
  end
end

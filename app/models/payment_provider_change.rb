class PaymentProviderChange < ApplicationRecord
  # Retain the IDs even if a user is later deleted. A nil user_id denotes the club default.
  def self.record!(target, provider, actor, card_mode:, wallet_enabled:, venmo_enabled:)
    target.with_lock do
      previous = target.payment_provider
      previous_mode = target.paypal_card_mode
      previous_venmo = target.paypal_venmo_enabled?
      previous_wallet = target.paypal_wallet_enabled?
      if target.is_a?(SiteSetting) && provider != "paypal"
        card_mode = previous_mode
        wallet_enabled = previous_wallet
        venmo_enabled = previous_venmo
      end
      target.assign_attributes(payment_provider: provider, paypal_card_mode: card_mode,
        paypal_wallet_enabled: wallet_enabled, paypal_venmo_enabled: venmo_enabled)
      return unless target.changed?

      target.save!
      create!(actor_id: actor.id, user_id: (target.id if target.is_a?(User)),
        previous_provider: previous, new_provider: provider,
        previous_paypal_card_mode: previous_mode, new_paypal_card_mode: card_mode,
        previous_paypal_wallet_enabled: previous_wallet, new_paypal_wallet_enabled: wallet_enabled,
        previous_paypal_venmo_enabled: previous_venmo, new_paypal_venmo_enabled: venmo_enabled)
    end
  end
end

module Admin::SensitiveAdminsHelper
  def self_removal_impact(kind)
    case kind
    when "super-admin"
      notes = [ "You’ll lose control of payment providers, processing fees, Finance Admin assignments and other Super Admin accounts." ]
      notes << "Your Technical Admin role keeps Jobs, monitoring and read-only access to club payment settings available." if current_user.technical_admin?
      notes << "Your Finance Admin role keeps reimbursement tools available." if current_user.finance_admin?
      notes.join(" ")
    when "technical"
      if current_user.platform_admin?
        "Your Super Admin role still lets you change Jobs, monitoring and individual payment settings."
      elsif current_user.finance_admin?
        "You’ll lose the ability to run jobs, change monitoring and open the individual payment settings page. You can still see payment providers on user profiles."
      else
        "You’ll lose the ability to run jobs, change monitoring and view club payment settings."
      end
    when "financial"
      "Your Super Admin role still lets you manage reimbursement accounts, requests and campsite reimbursements."
    end
  end
end

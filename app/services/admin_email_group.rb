class AdminEmailGroup < CccGroupWriter
  GROUPS = {
    "club_email" => { label: "Everyone Email Group", address: ClubEmailGroup::GROUP }.freeze,
    "welcome_wagon" => { label: "Welcome Wagon", address: "welcomewagon@cragmontclimbingclub.org" }.freeze,
    "leaders" => { label: "Leaders", address: "leaders@cragmontclimbingclub.org" }.freeze
  }.freeze

  def initialize(name, env: ENV)
    super(env: env)
    @address = GROUPS.fetch(name).fetch(:address)
  end

  private

  def members_path
    "/admin/directory/v1/groups/#{@address}/members"
  end
end

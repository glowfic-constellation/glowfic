# frozen_string_literal: true
class Api::V1::FavoritesController < Api::ApiController
  FAVORITE_PARAMS = [:user_id, :board_id, :post_id].freeze

  before_action :login_required

  resource_description do
    description "Viewing and modifying the current user's favorites"
  end

  api :GET, '/favorites', "Load the current user's favorites (users, continuities and posts), as on the grouped view of the Favorites page. " \
                          "Results are ordered by favorite type, then by the order the favorites were made. " \
                          "Favorited posts the current user cannot view are left out. " \
                          "To load the posts that result from these favorites, use GET /posts with favorites=true."
  header 'Authorization', 'Authorization token for a user in the format "Authorization" : "Bearer [token]"', required: true
  param :page, :number, required: false, desc: 'Page in results (25 per page)'
  error 401, "You must be logged in"
  error 422, "Invalid parameters provided"
  def index
    favorites = current_user.favorites
    visible_post_ids = Post.visible_to(current_user).select(:id)
    favorites = favorites.where.not(favorite_type: Post.to_s).or(favorites.where(favorite_type: Post.to_s, favorite_id: visible_post_ids))

    favorites = paginate favorites.includes(:favorite).order(:favorite_type, :id), per_page: 25
    render json: { favorites: favorites.map { |favorite| favorite_json(favorite) } }
  end

  api :POST, '/favorites', "Favorite a user, continuity or post for the current user, as the Favorite buttons on the site do. " \
                           "Give exactly one of user_id, board_id and post_id. " \
                           "Returns the new favorite with status 201, in the same format as GET /favorites. " \
                           "If the current user has already favorited it, returns the existing favorite with status 200."
  header 'Authorization', 'Authorization token for a user in the format "Authorization" : "Bearer [token]"', required: true
  param :user_id, :number, required: false, desc: "ID of a user to favorite. Users cannot favorite themselves."
  param :board_id, :number, required: false, desc: "ID of a continuity to favorite"
  param :post_id, :number, required: false, desc: "ID of a post to favorite. The post must be visible to the current user."
  error 401, "You must be logged in"
  error 403, "Post is not visible to the user"
  error 404, "User, continuity or post not found"
  error 422, "Invalid parameters provided, or the favorite could not be saved"
  def create
    given = FAVORITE_PARAMS.select { |key| params[key].present? }
    unless given.one?
      error = { message: given.empty? ? "No favorite specified." : "Only one of user_id, board_id and post_id can be given." }
      render json: { errors: [error] }, status: :unprocessable_content and return
    end
    return unless (favoritable = find_favoritable)

    favorite = Favorite.find_or_initialize_by(user: current_user, favorite: favoritable)
    render json: favorite_json(favorite) and return if favorite.persisted?

    unless favorite.save
      errors = favorite.errors.full_messages.map { |msg| { message: msg } }
      render json: { errors: errors }, status: :unprocessable_content and return
    end

    render json: favorite_json(favorite), status: :created
  end

  api :DELETE, '/favorites/:id', "Remove one of the current user's favorites"
  header 'Authorization', 'Authorization token for a user in the format "Authorization" : "Bearer [token]"', required: true
  param :id, :number, required: true, desc: "Favorite ID"
  error 401, "You must be logged in"
  error 403, "Favorite does not belong to the user"
  error 404, "Favorite not found"
  error 422, "Invalid parameters provided"
  def destroy
    return unless (favorite = find_object(Favorite))
    access_denied and return unless favorite.user_id == current_user.id

    unless favorite.destroy
      error = { message: 'Favorite could not be removed.' }
      render json: { errors: [error] }, status: :unprocessable_content and return
    end

    head :no_content
  end

  private

  # The same lookups as the Favorite buttons on the site: deleted users cannot be favorited,
  # and a post must be visible to the current user.
  def find_favoritable
    if params[:user_id].present?
      favoritable = User.active.find_by(id: params[:user_id])
      name = 'User'
    elsif params[:board_id].present?
      favoritable = Board.find_by(id: params[:board_id])
      name = 'Continuity'
    else
      favoritable = Post.find_by(id: params[:post_id])
      name = 'Post'
    end

    unless favoritable
      error = { message: "#{name} could not be found." }
      render json: { errors: [error] }, status: :not_found and return
    end
    access_denied and return if favoritable.is_a?(Post) && !favoritable.visible_to?(current_user)
    favoritable
  end

  def favorite_json(favorite)
    {
      id: favorite.id,
      favorite_type: favorite.favorite_type,
      favorite_id: favorite.favorite_id,
      favorite: favorite.favorite.as_json(min: true),
    }
  end
end

class ApplicationController < ActionController::Base
  allow_browser versions: :modern
  stale_when_importmap_changes

  # The hosted demo (5b): look only. Before anything else runs, every change and check is refused with one line, and
  # nothing is served while the app's database user could write (it connects as the demo's reader alone).
  prepend_before_action :demo_look_only, if: -> { Demo.on? }

  rescue_from ActiveRecord::RecordNotFound, with: :record_not_found

  private

  def record_not_found
    flash[:alert] = "The record you were looking for could not be found."

    redirect_back(fallback_location: root_path)
  end

  def demo_look_only
    response.set_header("X-Robots-Tag", "noindex, nofollow") # kept out of search engines
    if Demo.writable?
      render plain: "The demo isn't served: its database user could change its record. It connects as its reader alone " \
                    "(#{Demo::READER}).", status: :service_unavailable
    elsif !request.get? && !request.head?
      redirect_back fallback_location: root_path, alert: Demo::REFUSED, status: :see_other
    end
  end
end

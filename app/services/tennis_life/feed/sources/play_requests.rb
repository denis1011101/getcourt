module TennisLife
  module Feed
    module Sources
      class PlayRequests < Base
        def ids
          snapshotted(PlayRequest.open).pluck(:id)
        end

        def weight
          3.0
        end
      end
    end
  end
end

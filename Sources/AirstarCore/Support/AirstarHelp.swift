/// Shared `--help` discussion text so examples stay consistent across commands and tests.
public enum AirstarHelp {
    public static let rootDiscussion = """
        Examples:
          airstar-cli devices
          airstar-cli devices --verbose
          airstar-cli info movie.mkv
          airstar-cli play movie.mkv --audio-lang eng --sub-lang eng
          airstar-cli cast movie.mkv
          airstar-cli cast movie.mkv -d "Living Room"
          airstar-cli cast movie.mkv -d "Living Room" --via airplay
          airstar-cli pair "Apple TV"

        During play or cast: space pauses, ←/→ seek 10s, ↑/↓ seek 60s, 0-9 jump by percent, q quits.
        """

    public static let devicesDiscussion = """
        Examples:
          airstar-cli devices
          airstar-cli devices --verbose
          airstar-cli devices --json
          airstar-cli devices --timeout 8
        """

    public static let infoDiscussion = """
        Examples:
          airstar-cli info movie.mkv
          airstar-cli info movie.mkv --audio-lang jpn
          airstar-cli info movie.mkv --sub-lang eng
          airstar-cli info movie.mkv --force-h264
        """

    public static let playDiscussion = """
        Examples:
          airstar-cli play movie.mkv
          airstar-cli play movie.mkv --audio-lang eng
          airstar-cli play movie.mkv --audio-track 2 --sub-track 1
          airstar-cli play movie.mkv --sub-lang eng
        """

    public static let castDiscussion = """
        Examples:
          airstar-cli cast movie.mkv
          airstar-cli cast movie.mkv -d "Living Room"
          airstar-cli cast movie.mkv -d "Living Room" --via googlecast
          airstar-cli cast movie.mkv -d "Living Room" --via airplay
          airstar-cli cast movie.mkv -d "Living Room" --audio-lang jpn --sub-lang eng
          airstar-cli cast movie.mkv -d "Living Room" --force-h264
        """

    public static let pairDiscussion = """
        Examples:
          airstar-cli pair "Apple TV"
          airstar-cli pair "Apple TV" --pin 1234
          airstar-cli pair "Apple TV" --forget
        """
}

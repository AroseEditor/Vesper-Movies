package torrserverkit

import "mime"

func init() {
	for ext, t := range map[string]string{
		".mkv":  "video/x-matroska",
		".mk3d": "video/x-matroska",
		".mka":  "audio/x-matroska",
		".webm": "video/webm",
		".mp4":  "video/mp4",
		".m4v":  "video/x-m4v",
		".mov":  "video/quicktime",
		".avi":  "video/x-msvideo",
		".ts":   "video/mp2t",
		".m2ts": "video/mp2t",
		".mts":  "video/mp2t",
		".wmv":  "video/x-ms-wmv",
		".flv":  "video/x-flv",
		".mpg":  "video/mpeg",
		".mpeg": "video/mpeg",
		".vob":  "video/mpeg",
		".mp3":  "audio/mpeg",
		".m4a":  "audio/mp4",
		".flac": "audio/flac",
		".srt":  "application/x-subrip",
		".vtt":  "text/vtt",
		".ass":  "text/x-ssa",
		".ssa":  "text/x-ssa",
	} {
		_ = mime.AddExtensionType(ext, t)
	}
}

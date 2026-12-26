{
  config,
  lib,
  ...
}:
let
  cfg = config.frogix.xdg;
  opens = app: types: lib.genAttrs types (_: [ app ]);
in
{
  options.frogix."xdg".enable = lib.mkOption {
    type = lib.types.bool;
    default = config.frogix.enable;
    description = "mime default applications";
  };

  config = lib.mkIf cfg.enable {
    xdg.mimeApps.enable = true;
    xdg.mimeApps.defaultApplications =
      opens "org.gnome.Loupe.desktop" [
        "image/png"
        "image/jpeg"
        "image/jpg"
        "image/gif"
        "image/webp"
        "image/avif"
        "image/heic"
        "image/jxl"
        "image/bmp"
        "image/tiff"
        "image/svg+xml"
      ]
      // opens "mpv.desktop" [
        "video/mp4"
        "video/x-matroska"
        "video/webm"
        "video/quicktime"
        "video/x-msvideo"
        "video/mpeg"
        "video/x-flv"
        "video/3gpp"
        "video/ogg"
        "audio/mpeg"
        "audio/flac"
        "audio/x-flac"
        "audio/ogg"
        "audio/x-vorbis+ogg"
        "audio/opus"
        "audio/mp4"
        "audio/aac"
        "audio/wav"
        "audio/x-wav"
        "audio/x-m4a"
        "x-scheme-handler/music"
      ]
      // opens "org.gnome.FileRoller.desktop" [
        "application/zip"
        "application/x-7z-compressed"
        "application/vnd.rar"
        "application/x-rar"
        "application/x-tar"
        "application/gzip"
        "application/x-compressed-tar"
        "application/x-bzip2-compressed-tar"
        "application/x-xz-compressed-tar"
        "application/x-zstd-compressed-tar"
      ]
      // {
        "inode/directory" = [ "nemo.desktop" ];
      }
      # the browser and the editor are frogix areas that can be switched off;
      # leave those defaults unset then so a host (or another app) can claim them.
      // lib.optionalAttrs config.frogix.qutebrowser.enable {
        # Web
        "text/html" = [ "org.qutebrowser.qutebrowser.desktop" ];
        "x-scheme-handler/http" = [ "org.qutebrowser.qutebrowser.desktop" ];
        "x-scheme-handler/https" = [ "org.qutebrowser.qutebrowser.desktop" ];
        "x-scheme-handler/ftp" = [ "org.qutebrowser.qutebrowser.desktop" ];
        "application/xhtml+xml" = [ "org.qutebrowser.qutebrowser.desktop" ];
        "application/xml" = [ "org.qutebrowser.qutebrowser.desktop" ];

        # PDF and docs
        "application/pdf" = [ "org.qutebrowser.qutebrowser.desktop" ];
      }
      // lib.optionalAttrs config.frogix.emacs.enable {
        # Text and code
        "text/plain" = [ "emacsclient.desktop" ];
        "text/markdown" = [ "emacsclient.desktop" ];
        "text/x-markdown" = [ "emacsclient.desktop" ];
        "text/x-org" = [ "emacsclient.desktop" ];
        "text/css" = [ "emacsclient.desktop" ];
        "text/javascript" = [ "emacsclient.desktop" ];
        "text/x-python" = [ "emacsclient.desktop" ];
        "text/x-shellscript" = [ "emacsclient.desktop" ];
        "text/x-csrc" = [ "emacsclient.desktop" ];
        "text/xml" = [ "emacsclient.desktop" ];
        "application/json" = [ "emacsclient.desktop" ];
        "application/x-nix" = [ "emacsclient.desktop" ];
      };
  };
}

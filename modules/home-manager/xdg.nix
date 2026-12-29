{
  config,
  lib,
  ...
}:
let
  cfg = config.frogix.xdg;

  app =
    displayName: description: default:
    lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      inherit default;
      defaultText = lib.literalMD "the app frogix installs for it, if that area is enabled";
      example = "firefox.desktop";
      description = "app that opens ${description}, as the name of its desktop file. null leaves it to other settings";
    }
    // {
      ui = {
        inherit displayName;
        summary = "Desktop file name";
        input = "app";
      };
    };
  # the browser and the editor are frogix areas that can be switched off
  browser = if config.frogix.qutebrowser.enable then "org.qutebrowser.qutebrowser.desktop" else null;
  editor = if config.frogix.emacs.enable then "emacsclient.desktop" else null;
in
{
  options.frogix."xdg" = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = "mime default applications";
      }
      // {
        ui = {
          displayName = "Default apps";
          summary = "Which app opens what";
          area = "Default apps";
          category = "Desktop";
        };
      };
    apps = {
      web = app "Web links" "links and web pages" browser;
      documents = app "PDF documents" "PDF documents" browser;
      text = app "Text and code" "text and code" editor;
      images = app "Pictures" "pictures" "org.gnome.Loupe.desktop";
      video = app "Videos" "videos" "mpv.desktop";
      music = app "Music" "music" "mpv.desktop";
      archives = app "Archives" "archives" "org.gnome.FileRoller.desktop";
      files = app "Folders" "folders" "nemo.desktop";
    };
    types = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      internal = true;
      readOnly = true;
      description = "mime types behind each of frogix.xdg.apps; the first one stands for the group";
      default = {
        web = [
          "text/html"
          "x-scheme-handler/http"
          "x-scheme-handler/https"
          "x-scheme-handler/ftp"
          "application/xhtml+xml"
          "application/xml"
        ];
        documents = [ "application/pdf" ];
        text = [
          "text/plain"
          "text/markdown"
          "text/x-markdown"
          "text/x-org"
          "text/css"
          "text/javascript"
          "text/x-python"
          "text/x-shellscript"
          "text/x-csrc"
          "text/xml"
          "application/json"
          "application/x-nix"
        ];
        images = [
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
        ];
        video = [
          "video/mp4"
          "video/x-matroska"
          "video/webm"
          "video/quicktime"
          "video/x-msvideo"
          "video/mpeg"
          "video/x-flv"
          "video/3gpp"
          "video/ogg"
        ];
        music = [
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
        ];
        archives = [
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
        ];
        files = [ "inode/directory" ];
      };
    };
  };

  config = lib.mkIf cfg.enable {
    xdg.mimeApps.enable = true;
    xdg.mimeApps.defaultApplications = lib.concatMapAttrs (
      kind: types:
      lib.optionalAttrs (cfg.apps.${kind} != null) (lib.genAttrs types (_: [ cfg.apps.${kind} ]))
    ) cfg.types;
  };
}

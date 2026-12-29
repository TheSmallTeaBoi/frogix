{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.daylight;
  hasLocation = cfg.latitude != null && cfg.longitude != null;

  timeType = lib.types.strMatching "([01][0-9]|2[0-3]):[0-5][0-9]";

  # Prints "day" or "night". The sun maths is the usual NOAA approximation
  # (within a couple of minutes), computed locally so auto modes work offline.
  frogix-daylight = pkgs.writeShellApplication {
    name = "frogix-daylight";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      exec python3 ${pkgs.writeText "frogix-daylight.py" ''
        import math
        from datetime import datetime, timezone

        LOCATION = ${
          if hasLocation then "(${toString cfg.latitude}, ${toString cfg.longitude})" else "None"
        }
        SUNRISE, SUNSET = "${cfg.sunrise}", "${cfg.sunset}"


        def sun_is_up(lat, lon, now):
            g = 2 * math.pi / 365 * (now.timetuple().tm_yday - 1 + (now.hour - 12) / 24)
            eqtime = 229.18 * (0.000075 + 0.001868 * math.cos(g) - 0.032077 * math.sin(g)
                               - 0.014615 * math.cos(2 * g) - 0.040849 * math.sin(2 * g))
            decl = (0.006918 - 0.399912 * math.cos(g) + 0.070257 * math.sin(g)
                    - 0.006758 * math.cos(2 * g) + 0.000907 * math.sin(2 * g)
                    - 0.002697 * math.cos(3 * g) + 0.00148 * math.sin(3 * g))
            lat = math.radians(lat)
            minutes = now.hour * 60 + now.minute
            hour_angle = math.radians((minutes + eqtime + 4 * lon) / 4 - 180)
            altitude = math.asin(math.sin(lat) * math.sin(decl)
                                 + math.cos(lat) * math.cos(decl) * math.cos(hour_angle))
            # -0.833 deg: refraction plus the solar disc's radius
            return math.degrees(altitude) > -0.833


        if LOCATION:
            day = sun_is_up(*LOCATION, datetime.now(timezone.utc))
        else:
            now = datetime.now().strftime("%H:%M")
            if SUNRISE <= SUNSET:
                day = SUNRISE <= now < SUNSET
            else:
                day = now >= SUNRISE or now < SUNSET
        print("day" if day else "night")
      ''}
    '';
  };
in
{
  options.frogix.daylight = {
    nightLight =
      lib.mkOption {
        type = lib.types.enum [
          "off"
          "on"
          "auto"
        ];
        default = "off";
        description = "warmer screen colours: always, or from sunset to sunrise with auto";
      }
      // {
        ui = {
          displayName = "Night light";
          summary = "Warmer colours at night";
        };
      };
    warmth =
      lib.mkOption {
        type = lib.types.ints.between 2500 6000;
        default = 4000;
        description = "colour temperature of the night light in kelvin; lower is warmer";
      }
      // {
        ui = {
          displayName = "Warmth";
          summary = "Kelvin; lower is warmer";
          unit = "K";
        };
      };
    latitude =
      lib.mkOption {
        type = lib.types.nullOr (lib.types.numbers.between (-90) 90);
        default = null;
        example = 51.5;
        description = ''
          latitude used to work out sunrise and sunset for the auto appearance
          and auto night light modes, and for vitrina's weather readout; set
          together with longitude. When unset, the fixed sunrise and sunset times
          below apply and weather is hidden
        '';
      }
      // {
        ui = {
          displayName = "Latitude";
          summary = "For sunrise, sunset and weather";
          area = "Day and night";
          category = "Appearance";
        };
      };
    longitude =
      lib.mkOption {
        type = lib.types.nullOr (lib.types.numbers.between (-180) 180);
        default = null;
        example = -0.13;
        description = "longitude (east positive) paired with frogix.daylight.latitude";
      }
      // {
        ui = {
          displayName = "Longitude";
          summary = "East is positive";
        };
      };
    sunrise =
      lib.mkOption {
        type = timeType;
        default = "07:00";
        description = "local HH:MM the auto modes switch to day when no location is set";
      }
      // {
        ui = {
          displayName = "Day starts";
          summary = "HH:MM, if no location";
          input = "time";
        };
      };
    sunset =
      lib.mkOption {
        type = timeType;
        default = "19:00";
        description = "local HH:MM the auto modes switch to night when no location is set";
      }
      // {
        ui = {
          displayName = "Night starts";
          summary = "HH:MM, if no location";
          input = "time";
        };
      };
    package = lib.mkOption {
      type = lib.types.package;
      internal = true;
      readOnly = true;
      default = frogix-daylight;
      defaultText = lib.literalMD "generated `frogix-daylight` script";
      description = "script printing day or night, shared by the auto modes";
    };
    wlsunsetArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      internal = true;
      readOnly = true;
      default =
        if hasLocation then
          [
            "-l"
            (toString cfg.latitude)
            "-L"
            (toString cfg.longitude)
          ]
        else
          [
            "-S"
            cfg.sunrise
            "-s"
            cfg.sunset
            "-d"
            "1800"
          ];
      defaultText = lib.literalMD "derived from the location or fixed times";
      description = "the same schedule as wlsunset flags";
    };
  };

  config.assertions = [
    {
      assertion = (cfg.latitude == null) == (cfg.longitude == null);
      message = "frogix.daylight: set latitude and longitude together, or neither";
    }
  ];
}

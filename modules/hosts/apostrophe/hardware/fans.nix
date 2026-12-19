{ ... }:
{
  flake.nixosModules.apostropheFans =
    { config, lib, ... }:
    let
      # Saved AC Manual profile from Armoury Crate on this FX707ZM. Both fans
      # use the same eight points. ASUS hwmon expects 0–255 PWM duty values.
      temperatures = [
        30
        40
        50
        60
        70
        80
        90
        100
      ];
      percentages = [
        20
        30
        40
        50
        65
        80
        100
        100
      ];
      asRonArray = values: "(" + lib.concatMapStringsSep ", " toString values + ")";
      pwm = map (percent: builtins.div (percent * 255 + 50) 100) percentages;
      fan =
        enabled: name:
        "(fan: ${name}, pwm: ${asRonArray pwm}, temp: ${asRonArray temperatures}, enabled: ${lib.boolToString enabled})";
      curves =
        enabled:
        lib.concatMapStringsSep ",\n            " (fan enabled) [
          "CPU"
          "GPU"
        ];
    in
    {
      # asusd restores the active profile and its curves on boot, profile
      # changes and resume. It expects a nonempty Balanced entry to keep a
      # supplied config. Disabled entries leave fan control to the firmware.
      # Keep custom curves disabled on Linux: on this FX707ZM, asusd writing
      # custom PWM curves during the cold-boot balanced -> performance switch
      # coincided with the EC latching MSR 0x64F bit 10 (400 MHz / ~7.5W)
      # until Windows or an EC reset clears it. Windows Armoury Crate Manual
      # mode is unaffected.
      services.asusd.fanCurvesConfig.text = ''
        (
            profiles: (
                balanced: [
                    ${curves false},
                ],
                performance: [
                    ${curves false},
                ],
                quiet: [
                    ${curves false},
                ],
                custom: [
                    ${curves false},
                ],
            ),
        )
      '';
      systemd.services.asusd.restartTriggers = [ config.environment.etc."asusd/fan_curves.ron".source ];
    };
}

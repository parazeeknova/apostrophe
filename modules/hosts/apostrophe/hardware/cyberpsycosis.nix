{ ... }:
{
  flake.nixosModules.apostropheCyberpsycosis =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.apostrophe.cyberpsycosis;

      pythonEnv = pkgs.python3.withPackages (p: [
        p.dbus-python
        p.pygobject3
      ]);

      settingsFile = pkgs.writeText "cyberpsycosis.json" (
        builtins.toJSON {
          profile_name = cfg.profileName;
          require_ac = cfg.requireAc;
          trigger_profiles = cfg.triggerProfiles;
          gpu = {
            enable = cfg.gpu.enable;
            core_offset_mhz = cfg.gpu.coreOffsetMhz;
            memory_offset_mhz = cfg.gpu.memoryOffsetMhz;
            power_limit_watts = cfg.gpu.powerLimitWatts;
          };
          cpu = {
            msr_pl1_uw = cfg.cpu.msrPl1Watts * 1000000;
            msr_pl2_uw = cfg.cpu.msrPl2Watts * 1000000;
            mmio_pl1_uw = cfg.cpu.mmioPl1Watts * 1000000;
            mmio_pl2_uw = cfg.cpu.mmioPl2Watts * 1000000;
          };
          guard = {
            enable = cfg.guard.enable;
            clamp_freq_khz = cfg.guard.clampFreqKhz;
            max_safe_temp_mc = cfg.guard.maxSafeTempC * 1000;
            notify_user = cfg.guard.notifyUser;
            notify_uid = cfg.guard.notifyUid;
          };
        }
      );

      daemonScript = pkgs.writeScript "apos-cyberpsycosisd" ''
        #!${lib.getExe pythonEnv}
        import ctypes
        import glob
        import json
        import os
        import signal
        import socket
        import struct
        import subprocess
        import sys
        import time

        import dbus
        from dbus.mainloop.glib import DBusGMainLoop
        from gi.repository import GLib

        CONFIG_PATH = "${settingsFile}"
        RUNTIME_DIR = "/run/apos-cyberpsycosis"
        STATUS_PATH = os.path.join(RUNTIME_DIR, "status.json")
        SOCK_PATH = os.path.join(RUNTIME_DIR, "control.sock")
        PLATFORM_PROFILE_PATH = "/sys/firmware/acpi/platform_profile"
        ACAD_ONLINE_PATH = "/sys/class/power_supply/ACAD/online"
        MSR_PATH = "/dev/cpu/0/msr"
        NVML_LIB_PATH = "/run/opengl-driver/lib/libnvidia-ml.so.1"

        ASUSD_BUS = "xyz.ljones.Asusd"
        ASUSD_PATH = "/xyz/ljones"
        ASUSD_IFACE = "xyz.ljones.Platform"
        ASUSD_PROFILE_MAP = {0: "balanced", 1: "performance", 2: "quiet"}

        MSR_REGS = {
            "ia32_perf_status": 0x198,
            "ia32_therm_status": 0x19C,
            "ia32_package_therm_status": 0x1B1,
            "power_ctl": 0x1FC,
            "vr_current_config": 0x601,
            "rapl_power_unit": 0x606,
            "pkg_power_limit": 0x610,
            "perf_limit_reasons": 0x64F,
            "platform_power_limit": 0x65C,
            "hwp_request": 0x774,
        }

        PERF_LIMIT_BITS = {
            0: "PROCHOT",
            1: "Thermal",
            5: "RATL",
            6: "VR_Thermal",
            7: "VR_TDC",
            8: "Other",
            9: "RAPL_EDP",
            10: "Pkg_Platform_Power_Limit",
            11: "Max_Turbo_Limit",
        }

        NVML_CLOCK_TYPE_GPC = 0
        NVML_CLOCK_TYPE_MEM = 2
        NVML_CLOCK_OFFSET_V1 = 1


        class NvmlClockOffset(ctypes.Structure):
            _fields_ = [
                ("version", ctypes.c_uint),
                ("type", ctypes.c_uint),
                ("pstate", ctypes.c_uint),
                ("clockOffsetMHz", ctypes.c_int),
                ("minClockOffsetMHz", ctypes.c_int),
                ("maxClockOffsetMHz", ctypes.c_int),
            ]


        def log(msg: str) -> None:
            print(msg, flush=True)


        def read_text(path: str):
            try:
                with open(path, "r", encoding="utf-8") as fh:
                    return fh.read().strip()
            except OSError:
                return None


        def read_int(path: str):
            raw = read_text(path)
            if raw is None:
                return None
            try:
                return int(raw)
            except ValueError:
                return None


        def write_text(path: str, value: str) -> bool:
            try:
                with open(path, "w", encoding="utf-8") as fh:
                    fh.write(value)
                return True
            except OSError as exc:
                log(f"write failed: {path}={value!r} ({exc})")
                return False


        class NvmlController:
            def __init__(self) -> None:
                self._lib = None
                self._handle = None
                self._ver = ctypes.sizeof(NvmlClockOffset) | (NVML_CLOCK_OFFSET_V1 << 24)
                self._default_pl_mw = None

            def ensure_open(self) -> bool:
                if self._handle is not None:
                    return True
                if not os.path.exists(NVML_LIB_PATH):
                    return False
                try:
                    lib = ctypes.CDLL(NVML_LIB_PATH)
                    if lib.nvmlInit_v2() != 0:
                        return False
                    handle = ctypes.c_void_p()
                    if lib.nvmlDeviceGetHandleByIndex_v2(0, ctypes.byref(handle)) != 0:
                        lib.nvmlShutdown()
                        return False
                    self._lib = lib
                    self._handle = handle
                    pl = ctypes.c_uint()
                    if lib.nvmlDeviceGetPowerManagementDefaultLimit(handle, ctypes.byref(pl)) == 0:
                        self._default_pl_mw = int(pl.value)
                    return True
                except OSError as exc:
                    log(f"nvml init failed: {exc}")
                    return False

            def close(self) -> None:
                if self._lib is not None:
                    try:
                        self._lib.nvmlShutdown()
                    except Exception:
                        pass
                self._lib = None
                self._handle = None

            def get_offset(self, clock_type: int):
                if not self.ensure_open():
                    return None
                info = NvmlClockOffset(version=self._ver, type=clock_type, pstate=0)
                if self._lib.nvmlDeviceGetClockOffsets(self._handle, ctypes.byref(info)) == 0:
                    return {
                        "current_mhz": int(info.clockOffsetMHz),
                        "min_mhz": int(info.minClockOffsetMHz),
                        "max_mhz": int(info.maxClockOffsetMHz),
                    }
                val = ctypes.c_int()
                fn = (
                    self._lib.nvmlDeviceGetGpcClkVfOffset
                    if clock_type == NVML_CLOCK_TYPE_GPC
                    else self._lib.nvmlDeviceGetMemClkVfOffset
                )
                if fn(self._handle, ctypes.byref(val)) == 0:
                    return {"current_mhz": int(val.value), "min_mhz": None, "max_mhz": None}
                return None

            def set_offset(self, clock_type: int, target_mhz: int):
                if not self.ensure_open():
                    return False, "nvml_unavailable"
                cur = self.get_offset(clock_type)
                if cur is None:
                    return False, "offset_query_failed"
                clamped = int(target_mhz)
                if cur["min_mhz"] is not None and cur["max_mhz"] is not None:
                    clamped = max(cur["min_mhz"], min(cur["max_mhz"], clamped))
                if cur["current_mhz"] == clamped:
                    return True, f"unchanged:{clamped}"
                info = NvmlClockOffset(
                    version=self._ver,
                    type=clock_type,
                    pstate=0,
                    clockOffsetMHz=clamped,
                )
                rc = self._lib.nvmlDeviceSetClockOffsets(self._handle, ctypes.byref(info))
                if rc == 0:
                    return True, f"{cur['current_mhz']}->{clamped}"
                fn = (
                    self._lib.nvmlDeviceSetGpcClkVfOffset
                    if clock_type == NVML_CLOCK_TYPE_GPC
                    else self._lib.nvmlDeviceSetMemClkVfOffset
                )
                rc2 = fn(self._handle, ctypes.c_int(clamped))
                if rc2 == 0:
                    return True, f"{cur['current_mhz']}->{clamped}"
                return False, f"nvml_rc={rc}/{rc2}"

            def set_power_limit(self, target_watts):
                if target_watts is None or not self.ensure_open():
                    return None
                lo, hi = ctypes.c_uint(), ctypes.c_uint()
                if self._lib.nvmlDeviceGetPowerManagementLimitConstraints(
                    self._handle, ctypes.byref(lo), ctypes.byref(hi)
                ) != 0:
                    return "pl_constraints_failed"
                mw = max(int(lo.value), min(int(hi.value), int(target_watts) * 1000))
                rc = self._lib.nvmlDeviceSetPowerManagementLimit(self._handle, ctypes.c_uint(mw))
                return f"pl_mw={mw}:rc={rc}"

            def restore_default_power_limit(self):
                if self._default_pl_mw is None or not self.ensure_open():
                    return None
                rc = self._lib.nvmlDeviceSetPowerManagementLimit(
                    self._handle, ctypes.c_uint(self._default_pl_mw)
                )
                return f"pl_default_mw={self._default_pl_mw}:rc={rc}"

            def snapshot(self):
                if not self.ensure_open():
                    return {"available": False}
                return {
                    "available": True,
                    "gpc": self.get_offset(NVML_CLOCK_TYPE_GPC),
                    "mem": self.get_offset(NVML_CLOCK_TYPE_MEM),
                    "default_pl_mw": self._default_pl_mw,
                }


        def cpu_freq_stats():
            cur, mx = [], []
            for entry in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq"):
                c = read_int(os.path.join(entry, "scaling_cur_freq"))
                m = read_int(os.path.join(entry, "scaling_max_freq"))
                if c is not None:
                    cur.append(c)
                if m is not None:
                    mx.append(m)
            if not cur or not mx:
                return None
            return {
                "min_khz": min(cur),
                "max_khz": max(cur),
                "avg_khz": sum(cur) // len(cur),
                "scaling_max_khz": max(mx),
                "cores": len(cur),
            }


        def max_cpu_temp_mc():
            temps = []
            for hw in glob.glob("/sys/class/hwmon/hwmon*"):
                if read_text(os.path.join(hw, "name")) not in ("coretemp", "k10temp"):
                    continue
                for tp in glob.glob(os.path.join(hw, "temp*_input")):
                    t = read_int(tp)
                    if t is not None:
                        temps.append(t)
            return max(temps) if temps else None


        def read_rapl():
            out = {}
            for key, base in (
                ("msr", "/sys/class/powercap/intel-rapl:0"),
                ("mmio", "/sys/class/powercap/intel-rapl-mmio:0"),
            ):
                out[key] = {
                    "pl1_uw": read_int(os.path.join(base, "constraint_0_power_limit_uw")),
                    "pl2_uw": read_int(os.path.join(base, "constraint_1_power_limit_uw")),
                }
            return out


        def read_msrs():
            if not os.path.exists(MSR_PATH):
                return {}
            out = {}
            try:
                fd = os.open(MSR_PATH, os.O_RDONLY)
            except OSError:
                return {}
            try:
                for name, addr in MSR_REGS.items():
                    try:
                        raw = os.pread(fd, 8, addr)
                        if len(raw) == 8:
                            out[name] = hex(struct.unpack("<Q", raw)[0])
                    except OSError:
                        pass
            finally:
                os.close(fd)
            return out


        def decode_perf_limit(msrs):
            raw = msrs.get("perf_limit_reasons")
            if not raw:
                return []
            val = int(raw, 16)
            return [name for bit, name in PERF_LIMIT_BITS.items() if (val >> bit) & 1]


        def confirm_clamped_under_load(clamp_freq_khz: int, max_safe_temp_mc: int):
            stats = cpu_freq_stats()
            temp_mc = max_cpu_temp_mc()
            if (
                stats is None
                or stats["scaling_max_khz"] < 2_000_000
                or stats["max_khz"] > clamp_freq_khz
                or (temp_mc is not None and temp_mc >= max_safe_temp_mc)
            ):
                return False, stats, temp_mc

            t0 = time.monotonic()
            mid_stats = None
            acc = 0
            while True:
                elapsed = time.monotonic() - t0
                if elapsed >= 0.045 and mid_stats is None:
                    mid_stats = cpu_freq_stats()
                if elapsed >= 0.085:
                    break
                for i in range(2000):
                    acc = (acc + i) & 0xFFFF
            end_stats = cpu_freq_stats()
            samples = [s for s in (mid_stats, end_stats) if s is not None]
            if not samples:
                return False, stats, temp_mc
            observed_max = max(s["max_khz"] for s in samples)
            merged = dict(samples[-1], observed_burst_max_khz=observed_max)
            return observed_max <= clamp_freq_khz, merged, max_cpu_temp_mc()


        def heal_rapl(cfg_cpu, rapl):
            actions = []
            checks = (
                ("msr", "/sys/class/powercap/intel-rapl:0", 0, cfg_cpu["msr_pl1_uw"], 45_000_000),
                ("msr", "/sys/class/powercap/intel-rapl:0", 1, cfg_cpu["msr_pl2_uw"], 90_000_000),
                ("mmio", "/sys/class/powercap/intel-rapl-mmio:0", 0, cfg_cpu["mmio_pl1_uw"], 45_000_000),
                ("mmio", "/sys/class/powercap/intel-rapl-mmio:0", 1, cfg_cpu["mmio_pl2_uw"], 90_000_000),
            )
            for domain, base, idx, target, floor in checks:
                cur = rapl.get(domain, {}).get(f"pl{idx + 1}_uw")
                if cur is not None and cur < floor:
                    if write_text(os.path.join(base, f"constraint_{idx}_power_limit_uw"), str(target)):
                        actions.append(f"restored {domain}_pl{idx + 1}:{cur}->{target}")
            return actions


        def disarm_custom_fan_curves():
            actions = []
            for hw in glob.glob("/sys/class/hwmon/hwmon*"):
                if read_text(os.path.join(hw, "name")) != "asus_custom_fan_curve":
                    continue
                for pwm in ("pwm1_enable", "pwm2_enable"):
                    path = os.path.join(hw, pwm)
                    if read_int(path) == 1 and write_text(path, "2"):
                        actions.append(f"disarmed {os.path.basename(hw)}/{pwm}:1->2")
            return actions


        class CyberpsycosisDaemon:
            def __init__(self, cfg) -> None:
                self.cfg = cfg
                self.nvml = NvmlController()
                self.loop = GLib.MainLoop()
                self._debounce_id = None
                self._udev_proc = None
                self._udev_watch_id = None
                self._sock = None
                self._sock_watch_id = None
                self._active = False
                self._latched = False
                self._notified = False
                self._profile_hint = None
                self._sleeping = False

            def notify_user(self, title: str, body: str) -> None:
                uid = str(self.cfg["guard"]["notify_uid"])
                user = self.cfg["guard"]["notify_user"]
                bus = f"/run/user/{uid}/bus"
                if not os.path.exists(bus):
                    return
                env = {
                    **os.environ,
                    "DBUS_SESSION_BUS_ADDRESS": f"unix:path={bus}",
                    "XDG_RUNTIME_DIR": f"/run/user/{uid}",
                }
                try:
                    subprocess.run(
                        [
                            "${lib.getExe' pkgs.util-linux "runuser"}",
                            "-u",
                            user,
                            "--",
                            "${lib.getExe pkgs.libnotify}",
                            "--urgency=critical",
                            "--app-name=apos-cyberpsycosis",
                            title,
                            body,
                        ],
                        env=env,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        timeout=5,
                        check=False,
                    )
                except Exception:
                    pass

            def on_ac(self) -> bool:
                return read_int(ACAD_ONLINE_PATH) == 1

            def current_profile(self) -> str:
                return read_text(PLATFORM_PROFILE_PATH) or self._profile_hint or "unknown"

            def wants_active(self, profile: str, ac_online: bool) -> bool:
                if self._sleeping or self._latched:
                    return False
                if self.cfg["require_ac"] and not ac_online:
                    return False
                return profile in self.cfg["trigger_profiles"]

            def apply_gpu(self, enable: bool):
                gcfg = self.cfg["gpu"]
                if not gcfg["enable"]:
                    return {"applied": False, "reason": "gpu_tuning_disabled"}
                core_target = int(gcfg["core_offset_mhz"]) if enable else 0
                mem_target = int(gcfg["memory_offset_mhz"]) if enable else 0
                ok_gpc, msg_gpc = self.nvml.set_offset(NVML_CLOCK_TYPE_GPC, core_target)
                ok_mem, msg_mem = self.nvml.set_offset(NVML_CLOCK_TYPE_MEM, mem_target)
                pl_msg = (
                    self.nvml.set_power_limit(gcfg["power_limit_watts"])
                    if enable
                    else self.nvml.restore_default_power_limit()
                )
                return {
                    "applied": enable,
                    "gpc_ok": ok_gpc,
                    "gpc": msg_gpc,
                    "mem_ok": ok_mem,
                    "mem": msg_mem,
                    "power_limit": pl_msg,
                }

            def write_status(self, payload) -> None:
                os.makedirs(RUNTIME_DIR, exist_ok=True)
                tmp = STATUS_PATH + ".tmp"
                with open(tmp, "w", encoding="utf-8") as fh:
                    json.dump(payload, fh, sort_keys=True)
                    fh.write("\n")
                os.replace(tmp, STATUS_PATH)
                os.chmod(STATUS_PATH, 0o644)

            def reconcile(self, reason: str, force_reset: bool = False):
                profile = self.current_profile()
                ac_online = self.on_ac()
                rapl = read_rapl()
                msrs = read_msrs()
                perf_limits = decode_perf_limit(msrs)
                actions = []
                freq_stats = cpu_freq_stats()
                temp_mc = max_cpu_temp_mc()

                if self.cfg["guard"]["enable"] and not self._sleeping:
                    clamped, freq_stats, temp_mc = confirm_clamped_under_load(
                        int(self.cfg["guard"]["clamp_freq_khz"]),
                        int(self.cfg["guard"]["max_safe_temp_mc"]),
                    )
                    if clamped:
                        actions.extend(heal_rapl(self.cfg["cpu"], rapl))
                        if actions:
                            time.sleep(0.4)
                            clamped, freq_stats, temp_mc = confirm_clamped_under_load(
                                int(self.cfg["guard"]["clamp_freq_khz"]),
                                int(self.cfg["guard"]["max_safe_temp_mc"]),
                            )
                    if clamped:
                        a_fan = disarm_custom_fan_curves()
                        if a_fan:
                            actions.extend(a_fan)
                            time.sleep(0.4)
                            clamped, freq_stats, temp_mc = confirm_clamped_under_load(
                                int(self.cfg["guard"]["clamp_freq_khz"]),
                                int(self.cfg["guard"]["max_safe_temp_mc"]),
                            )

                    was_latched = self._latched
                    self._latched = clamped
                    if clamped:
                        msrs = read_msrs()
                        perf_limits = decode_perf_limit(msrs)
                        if not self._notified:
                            self._notified = True
                            tc = f"{temp_mc // 1000}C" if temp_mc is not None else "N/A"
                            lim = ", ".join(perf_limits) or "unknown"
                            self.notify_user(
                                f"{self.cfg['profile_name']}: CPU clamped at 400 MHz",
                                f"Reason: {lim} at {tc} (event: {reason}). GPU OC pulled back "
                                "to stock. Perform EC reset (shutdown, unplug, hold Power 45s) "
                                "or reboot via Windows.",
                            )
                    elif was_latched:
                        log(f"400MHz latch cleared (event={reason})")
                        self._notified = False

                should_activate = (not force_reset) and self.wants_active(profile, ac_online)
                gpu_result = self.apply_gpu(should_activate)
                self._active = should_activate

                payload = {
                    "profile_name": self.cfg["profile_name"],
                    "event": reason,
                    "timestamp": time.time(),
                    "active": self._active,
                    "platform_profile": profile,
                    "ac_online": ac_online,
                    "sleeping": self._sleeping,
                    "cpu_latched_400mhz": self._latched,
                    "cpu_freq": freq_stats,
                    "cpu_max_temp_mc": temp_mc,
                    "active_limits": perf_limits,
                    "rapl": rapl,
                    "msrs": msrs,
                    "gpu_action": gpu_result,
                    "gpu_state": self.nvml.snapshot(),
                    "guard_actions": actions,
                }
                self.write_status(payload)
                log(
                    f"reconcile({reason}): active={self._active} profile={profile} "
                    f"ac={ac_online} latched={self._latched} gpu={gpu_result} actions={actions}"
                )
                return payload

            def schedule_reconcile(self, reason: str, delay_ms: int = 400) -> None:
                if self._debounce_id is not None:
                    GLib.source_remove(self._debounce_id)
                self._debounce_id = GLib.timeout_add(
                    delay_ms, self._run_scheduled, reason
                )

            def _run_scheduled(self, reason: str) -> bool:
                self._debounce_id = None
                try:
                    self.reconcile(reason)
                except Exception as exc:
                    log(f"reconcile error ({reason}): {exc}")
                return False

            def _on_asusd_props(self, interface, changed, invalidated) -> None:
                if interface != ASUSD_IFACE:
                    return
                if "PlatformProfile" in changed:
                    raw = int(changed["PlatformProfile"])
                    self._profile_hint = ASUSD_PROFILE_MAP.get(raw, f"raw:{raw}")
                    # Allow asusd a brief settle window after switching profile.
                    self.schedule_reconcile(f"dbus:platform_profile->{self._profile_hint}", 600)

            def _on_name_owner_changed(self, name, old_owner, new_owner) -> None:
                if name == ASUSD_BUS and new_owner:
                    self.schedule_reconcile("dbus:asusd_started", 800)

            def _on_prepare_for_sleep(self, going_to_sleep) -> None:
                if going_to_sleep:
                    self._sleeping = True
                    log("entering sleep: resetting GPU offsets cleanly")
                    self.reconcile("logind:sleep", force_reset=True)
                else:
                    self._sleeping = False
                    self.schedule_reconcile("logind:resume", 1500)

            def _start_udev_watch(self) -> None:
                self._udev_proc = subprocess.Popen(
                    [
                        "${lib.getExe' pkgs.systemd "udevadm"}",
                        "monitor",
                        "--udev",
                        "--subsystem-match=power_supply",
                    ],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                )
                fd = self._udev_proc.stdout.fileno()
                os.set_blocking(fd, False)
                self._udev_watch_id = GLib.io_add_watch(
                    fd, GLib.IO_IN | GLib.IO_HUP, self._on_udev_event
                )

            def _on_udev_event(self, fd, condition) -> bool:
                if condition & GLib.IO_HUP:
                    log("udevadm stream closed; restarting watch in 3s")
                    self._udev_watch_id = None
                    GLib.timeout_add(3000, self._restart_udev)
                    return False
                try:
                    data = os.read(fd, 4096)
                except BlockingIOError:
                    return True
                if not data:
                    return True
                text = data.decode("utf-8", errors="ignore")
                if "UDEV" in text and "power_supply" in text:
                    self.schedule_reconcile("udev:power_supply", 500)
                return True

            def _restart_udev(self) -> bool:
                if self._udev_proc is not None:
                    try:
                        self._udev_proc.terminate()
                        self._udev_proc.wait(timeout=2)
                    except Exception:
                        pass
                self._start_udev_watch()
                return False

            def _start_control_socket(self) -> None:
                os.makedirs(RUNTIME_DIR, exist_ok=True)
                if os.path.exists(SOCK_PATH):
                    os.unlink(SOCK_PATH)
                sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                sock.bind(SOCK_PATH)
                os.chmod(SOCK_PATH, 0o660)
                try:
                    import grp
                    gid = grp.getgrnam("wheel").gr_gid
                    os.chown(SOCK_PATH, 0, gid)
                except Exception:
                    pass
                sock.listen(8)
                sock.setblocking(False)
                self._sock = sock
                self._sock_watch_id = GLib.io_add_watch(
                    sock.fileno(), GLib.IO_IN, self._on_control_conn
                )

            def _on_control_conn(self, fd, condition) -> bool:
                try:
                    conn, _ = self._sock.accept()
                except OSError:
                    return True
                with conn:
                    conn.settimeout(2.0)
                    try:
                        cmd = conn.recv(256).decode("utf-8", errors="ignore").strip()
                        if cmd == "apply":
                            resp = self.reconcile("cli:apply")
                        elif cmd == "reset":
                            resp = self.reconcile("cli:reset", force_reset=True)
                        elif cmd == "check":
                            resp = self.reconcile("cli:check")
                        else:
                            resp = json.loads(read_text(STATUS_PATH) or "{}")
                        conn.sendall((json.dumps(resp) + "\n").encode("utf-8"))
                    except Exception as exc:
                        conn.sendall((json.dumps({"error": str(exc)}) + "\n").encode("utf-8"))
                return True

            def _connect_dbus(self) -> None:
                DBusGMainLoop(set_as_default=True)
                bus = dbus.SystemBus()
                bus.add_signal_receiver(
                    self._on_asusd_props,
                    signal_name="PropertiesChanged",
                    dbus_interface="org.freedesktop.DBus.Properties",
                    bus_name=ASUSD_BUS,
                    path=ASUSD_PATH,
                )
                bus.add_signal_receiver(
                    self._on_name_owner_changed,
                    signal_name="NameOwnerChanged",
                    dbus_interface="org.freedesktop.DBus",
                    path="/org/freedesktop/DBus",
                )
                bus.add_signal_receiver(
                    self._on_prepare_for_sleep,
                    signal_name="PrepareForSleep",
                    dbus_interface="org.freedesktop.login1.Manager",
                    bus_name="org.freedesktop.login1",
                    path="/org/freedesktop/login1",
                )

            def _on_signal(self, signum) -> bool:
                log(f"received signal {signum}; resetting GPU offsets and exiting")
                try:
                    self.reconcile(f"signal:{signum}", force_reset=True)
                except Exception as exc:
                    log(f"shutdown reset failed: {exc}")
                self.loop.quit()
                return False

            def run(self) -> int:
                os.makedirs(RUNTIME_DIR, exist_ok=True)
                self._connect_dbus()
                self._start_udev_watch()
                self._start_control_socket()
                GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, self._on_signal, signal.SIGTERM)
                GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGINT, self._on_signal, signal.SIGINT)

                log(f"apos-cyberpsycosisd started (profile={self.cfg['profile_name']})")
                self.reconcile("startup")
                # Also schedule one short settle check after asusd/login transitions settle.
                self.schedule_reconcile("post_boot_settle", 5000)

                try:
                    self.loop.run()
                finally:
                    if self._udev_proc is not None:
                        try:
                            self._udev_proc.terminate()
                            self._udev_proc.wait(timeout=2)
                        except Exception:
                            pass
                    if self._sock is not None:
                        self._sock.close()
                    if os.path.exists(SOCK_PATH):
                        try:
                            os.unlink(SOCK_PATH)
                        except OSError:
                            pass
                    self.nvml.close()
                return 0


        def main() -> int:
            with open(CONFIG_PATH, "r", encoding="utf-8") as fh:
                cfg = json.load(fh)
            return CyberpsycosisDaemon(cfg).run()


        if __name__ == "__main__":
            raise SystemExit(main())
      '';

      cliScript = pkgs.writeScriptBin "apos-cyberpsycosis" ''
        #!${lib.getExe pkgs.python3}
        import json
        import socket
        import sys

        STATUS_PATH = "/run/apos-cyberpsycosis/status.json"
        SOCK_PATH = "/run/apos-cyberpsycosis/control.sock"
        USAGE = "Usage: apos-cyberpsycosis [status | apply | reset | check]"


        def main() -> int:
            cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
            if cmd in ("-h", "--help"):
                print(USAGE)
                return 0
            if cmd == "status":
                try:
                    with open(STATUS_PATH, "r", encoding="utf-8") as fh:
                        data = json.load(fh)
                    print(json.dumps(data, indent=2, sort_keys=True))
                    return 0
                except OSError as exc:
                    print(f"apos-cyberpsycosis: {exc}", file=sys.stderr)
                    return 1
            if cmd not in ("apply", "reset", "check"):
                print(USAGE, file=sys.stderr)
                return 2
            try:
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
                    sock.settimeout(10.0)
                    sock.connect(SOCK_PATH)
                    sock.sendall((cmd + "\n").encode("utf-8"))
                    chunks = []
                    while True:
                        buf = sock.recv(4096)
                        if not buf:
                            break
                        chunks.append(buf)
                raw = b"".join(chunks).decode("utf-8", errors="replace").strip()
                print(json.dumps(json.loads(raw), indent=2, sort_keys=True))
                return 0
            except OSError as exc:
                print(f"apos-cyberpsycosis: {exc}", file=sys.stderr)
                return 1


        if __name__ == "__main__":
            raise SystemExit(main())
      '';
    in
    {
      options.apostrophe.cyberpsycosis = {
        enable = lib.mkEnableOption "event-driven Cyberpsycosis GPU/power profile daemon and 400 MHz EC latch guard";

        profileName = lib.mkOption {
          type = lib.types.str;
          default = "Cyberpsycosis";
          description = "Display name of the performance profile mirrored from Armoury Crate Manual mode.";
        };

        requireAc = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Apply GPU overclock offsets only when AC adapter (ACAD) is online.";
        };

        triggerProfiles = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ "performance" ];
          description = "ACPI platform_profile values that activate the Cyberpsycosis GPU profile.";
        };

        gpu = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Apply NVML clock offsets (no X11/Coolbits required) on matching profile and AC events.";
          };

          coreOffsetMhz = lib.mkOption {
            type = lib.types.int;
            default = 150;
            description = "NVIDIA core (GPC) clock offset in MHz (matches Armoury Crate Cyberpsycosis +150 MHz).";
          };

          memoryOffsetMhz = lib.mkOption {
            type = lib.types.int;
            default = 200;
            description = ''
              NVIDIA memory clock offset in NVML effective transfer rate MHz.
              Note: GDDR6 effective rate is 2x base clock (200 = +100 MHz actual,
              400 = +200 MHz actual). Clamped automatically to live NVML bounds.
            '';
          };

          powerLimitWatts = lib.mkOption {
            type = lib.types.nullOr lib.types.int;
            default = null;
            description = "Optional explicit GPU power limit in watts (1..140). Null keeps the driver/firmware default (100 W).";
          };
        };

        cpu = {
          msrPl1Watts = lib.mkOption {
            type = lib.types.int;
            default = 90;
            description = "Stock FX707ZM MSR RAPL PL1 target restored if software-clamped below 45 W.";
          };

          msrPl2Watts = lib.mkOption {
            type = lib.types.int;
            default = 115;
            description = "Stock FX707ZM MSR RAPL PL2 target restored if software-clamped below 90 W.";
          };

          mmioPl1Watts = lib.mkOption {
            type = lib.types.int;
            default = 45;
            description = "Stock FX707ZM MMIO RAPL PL1 target restored if software-clamped below 45 W.";
          };

          mmioPl2Watts = lib.mkOption {
            type = lib.types.int;
            default = 115;
            description = "Stock FX707ZM MMIO RAPL PL2 target restored if software-clamped below 90 W.";
          };
        };

        guard = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Run event-driven 400 MHz EC/PCU power-limit latch checks on boot, profile, AC, and resume events.";
          };

          clampFreqKhz = lib.mkOption {
            type = lib.types.int;
            default = 450000;
            description = "Maximum observed burst frequency (kHz) across all cores to classify a 400 MHz latch.";
          };

          maxSafeTempC = lib.mkOption {
            type = lib.types.int;
            default = 75;
            description = "Do not classify throttling below this temperature as thermal; above it, skip latch handling.";
          };

          notifyUser = lib.mkOption {
            type = lib.types.str;
            default = "parazeeknova";
            description = "Desktop user to notify once per unrecoverable 400 MHz EC latch.";
          };

          notifyUid = lib.mkOption {
            type = lib.types.int;
            default = 1000;
            description = "UID of notifyUser for locating the D-Bus session bus.";
          };
        };
      };

      config = lib.mkIf cfg.enable {
        # Expose read-only MSR telemetry (/dev/cpu/0/msr) for MSR 0x64F diagnostics.
        boot.kernelModules = [ "msr" ];

        environment.systemPackages = [ cliScript ];

        systemd.services.apos-cyberpsycosis = {
          description = "Event-driven Cyberpsycosis GPU/power profile daemon and EC latch guard";
          after = [
            "dbus.service"
            "asusd.service"
            "nvidia-persistenced.service"
            "systemd-logind.service"
            "multi-user.target"
          ];
          wants = [
            "asusd.service"
            "nvidia-persistenced.service"
          ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "simple";
            ExecStart = daemonScript;
            Restart = "on-failure";
            RestartSec = "3s";
            RuntimeDirectory = "apos-cyberpsycosis";
            RuntimeDirectoryMode = "0755";
            ProtectHome = true;
            PrivateTmp = true;
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_NETLINK"
            ];
            SyslogIdentifier = "apos-cyberpsycosis";
          };
        };
      };
    };
}

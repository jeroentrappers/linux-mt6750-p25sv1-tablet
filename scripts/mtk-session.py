"""mtk-session.py <mtk.py args...>: run mtkclient (../mtkclient checkout) with one extra:
the DA command "reset" ends the session with a DA shutdown in boot mode $MTK_BOOTMODE
(1 reboot into normal Android, 2 reboot into lk fastboot), as a watchdog reboot (mtkclient's own reset
only powers off).

On this board a plain power-off with the cable in comes back as KPOC charging, which needs the
power button; boot mode 1 or 2 keeps the test loop unattended.
"""
import os
import runpy
import sys
from pathlib import Path

CLIENT = Path(__file__).resolve().parent.parent / 'mtkclient'
sys.path.insert(0, str(CLIENT))
from mtkclient.Library.DA import mtk_da_handler  # noqa: E402

_orig = mtk_da_handler.DaHandler.handle_da_cmds


def shutdown_reboot(mtk, bootmode):
    """XFlash SHUTDOWN with enablewdt=1: the DA reboots the board through the watchdog into
    bootmode. mtkclient's own shutdown() always sends enablewdt=0, which just powers off."""
    from struct import pack
    da = mtk.daloader.da
    if not da.xsend(da.cmd.SHUTDOWN) or da.status() != 0:
        return False
    # hasflags, enablewdt, async_mode, bootmode, dl_bit, dont_resetrtc, leaveusb, reserved
    ok = da.xsend(pack('<IIIIIIII', 1, 1, 0, bootmode, 0, 0, 0, 0)) and da.status() == 0
    mtk.port.close(reset=True)
    return ok


def handle_da_cmds(self, mtk, cmd, args):
    mode = os.environ.get('MTK_BOOTMODE')
    if cmd == 'reset' and mode:
        ok = shutdown_reboot(mtk, int(mode))
        print(f'DA shutdown bootmode={mode}: {"sent" if ok else "FAILED"}', flush=True)
        return
    return _orig(self, mtk, cmd, args)


mtk_da_handler.DaHandler.handle_da_cmds = handle_da_cmds
os.chdir(CLIENT)
sys.argv = [str(CLIENT / 'mtk.py')] + sys.argv[1:]
runpy.run_path(str(CLIENT / 'mtk.py'), run_name='__main__')

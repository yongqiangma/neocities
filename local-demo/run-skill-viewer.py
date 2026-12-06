"""Run the official skill review viewer on macOS's Python 3.9.

Postpone type annotations at compilation time, without modifying the installed
skill or installing/upgrading Python. Pass the official viewer path first.
"""
import __future__
import sys
from pathlib import Path

viewer = Path(sys.argv.pop(1)).resolve()
sys.argv[0] = str(viewer)
namespace = {"__name__": "__main__", "__file__": str(viewer)}
code = compile(viewer.read_text(), str(viewer), "exec",
               flags=__future__.annotations.compiler_flag, dont_inherit=True)
exec(code, namespace)

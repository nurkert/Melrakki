# SPDX-License-Identifier: AGPL-3.0-or-later
"""python3 tool/gpu_time_test.py"""
import os
import subprocess
import sys
import tempfile
import unittest

TOOL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "gpu_time.py")
WORK = """<row><start-time id="1">0</start-time><duration id="2">1000000</duration>
<process id="3" fmt="graphics_prototype (1)"/></row>
<row><start-time id="4">8400000</start-time><duration ref="2"/><process ref="3"/></row>"""
OTHER = """<row><start-time id="1">0</start-time><duration id="2">1000000</duration>
<process id="3" fmt="WindowServer (2)"/></row>"""


class GpuTime(unittest.TestCase):
    def run_tool(self, *traces):
        with tempfile.TemporaryDirectory() as folder:
            paths = []
            for i, rows in enumerate(traces):
                paths.append(os.path.join(folder, f"{i}.xml"))
                with open(paths[-1], "w") as file:
                    file.write(f"<trace-query-result><node>{rows}</node></trace-query-result>")
            return subprocess.run(
                [sys.executable, TOOL, *paths], capture_output=True, text=True
            )

    def test_traces_with_work_succeed(self):
        result = self.run_tool(WORK, WORK)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.count("p50 1.000"), 2)

    def test_one_trace_without_work_fails_and_still_shows_the_others(self):
        for empty in ("", OTHER):
            result = self.run_tool(empty, WORK)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("0.xml", result.stderr)
            self.assertIn("p50 1.000", result.stdout)

    def test_no_trace_at_all_fails(self):
        self.assertNotEqual(self.run_tool().returncode, 0)


if __name__ == "__main__":
    unittest.main()

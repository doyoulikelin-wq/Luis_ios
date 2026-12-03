import unittest
import numpy as np

from codec_edges import grid_excess, intervals, measure


class EncodedEdges(unittest.TestCase):
    def test_drawn_outline_is_unchanged_between_formats(self):
        a = np.zeros((96, 96), np.uint8)
        a[12:84,16:80] = 255
        image = np.full((96, 96, 3), 230, np.uint8)
        image[12:84,16:80] = 12
        image[15:81,19:77] = 140
        result = measure(image,image.copy(),a)
        self.assertFalse(result["dark_alert"])
        self.assertEqual(result["grid"],0)
        fringe = image.copy()
        fringe[10:12,16:80] = 185
        result = measure(image,fringe,a)
        self.assertTrue(result["dark_alert"])
        self.assertGreaterEqual(result["dark_component"],100)

    def test_grid_in_actual_output_vs_texture_in_both(self):
        y, x = np.indices((96,96))
        checker = ((x//8+y//8)%2*24).astype(np.int16)
        eligible = np.ones_like(checker,dtype=bool)
        score,_,_,period = grid_excess(checker,eligible)
        self.assertGreaterEqual(score,23)
        self.assertIn(period,(8,16))
        self.assertEqual(grid_excess(checker-checker,eligible)[0],0)
        self.assertEqual(grid_excess(checker,np.zeros_like(eligible))[0],0)

    def test_duration_and_end_frame(self):
        self.assertEqual(intervals([{"a":a} for a in [1,0,1,1,1]],"a"),[[2,4]])


if __name__=="__main__":
    unittest.main()

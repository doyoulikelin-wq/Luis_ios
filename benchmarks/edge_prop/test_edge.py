import json
from pathlib import Path
import unittest
from PIL import Image,ImageDraw
import numpy as np
from edge_pilot111 import repair,step_stats
from edge_metrics import measure
from edge_rect import rectangle
from edge_scan import events

HERE=Path(__file__).resolve().parent
RULE=json.loads((HERE/"edge-rules.json").read_bytes())


class EdgeRegression(unittest.TestCase):
    def setUp(self):
        self.idle=Image.open(HERE/"edge-fixtures/01-F060.png").convert("RGBA")

    def test_native_ink_control(self):
        scores=measure(self.idle,RULE)
        for k,v in scores.items():
            self.assertLess(v["score"],RULE[k]["threshold"])

    def test_known_native_flower_rim(self):
        with Image.open(HERE/"edge-fixtures/29-F046.png") as pic:
            m=measure(pic,RULE)["rim"]
        self.assertGreater(m["score"],RULE["rim"]["threshold"])
        x,y,w,h=m["box"]
        self.assertLess(y,50)
        self.assertTrue(x<320<x+w)

    def test_controlled_shadow_and_grid(self):
        shadow=self.idle.copy()
        ImageDraw.Draw(shadow).ellipse((194,170,218,180),fill=(63,60,61,100))
        m=measure(shadow,RULE)
        self.assertGreater(m["shadow"]["score"],RULE["shadow"]["threshold"])
        self.assertEqual(m["shadow"]["box"][:2],[194,170])
        box=(224,160,320,256);patch=self.idle.crop(box)
        for size in (4,8):
            damaged=self.idle.copy()
            small=patch.resize((patch.width//size,patch.height//size),Image.Resampling.BOX)
            damaged.paste(small.resize(patch.size,Image.Resampling.NEAREST),box)
            g=measure(damaged,RULE)["grid"]
            self.assertGreater(g["score"],RULE["grid"]["threshold"])
            self.assertTrue(224<=g["box"][0]<320 and 160<=g["box"][1]<256)

    def test_track_and_corner(self):
        row=lambda x:{"grid":{"score":30,"box":[x,50,32,32]}}
        self.assertFalse(events([row(0),row(100),row(0)],"grid",RULE))
        self.assertTrue(events([row(0),row(1),row(0)],"grid",RULE))
        natural=Image.new("RGBA",(100,80),(180,185,197,135))
        self.assertIsNone(rectangle(natural))
        ImageDraw.Draw(natural).rectangle((32,21,63,54),fill=(180,185,197,90))
        self.assertIsNotNone(rectangle(natural))

    def test_native_shadow_seam_and_protected_pixels(self):
        with Image.open(HERE/"edge-fixtures/111-F063.png") as pic:
            self.assertEqual(rectangle(pic)["corner"],[305,335])
            source=np.asarray(pic)
            repaired,allowed=repair(source)
        self.assertTrue(np.array_equal(source[~allowed],repaired[~allowed]))
        self.assertGreater(step_stats(source)["horizontal_median"],40)
        for value in step_stats(repaired).values():
            self.assertLessEqual(value,10)

if __name__=="__main__": unittest.main()

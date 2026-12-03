import hashlib
from pathlib import Path
import unittest

import numpy as np
from PIL import Image
from prop_scan import (P, brush_floor, events, glyph_coverage, measure_paper, paper_inset, phase_at,
                       register_patch, runs, sample_blob, texture_impulses)
from prop_sweat39 import deep_pixels


class PropBenchmarkTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        file=Path(__file__).with_name("prop-regressions.npz")
        assert hashlib.sha256(file.read_bytes()).hexdigest()=="1badbda33be665066ea1616baf1a7c53d092217ed536d38bfeaf085694906b36"
        with np.load(file,allow_pickle=False) as data:
            cls.samples={key:data[key].copy() for key in data.files}

    def paper(self,kind,f):
        image=np.full((360,640,4),255,"uint8");x,y,X,Y=paper_inset(f,phase_at(f))
        image[y:Y,x:X]=self.samples[f"{kind}_{f}"]
        return measure_paper(f,image)

    def test_original_opaque_sheet_and_wrong_phase(self):
        self.assertEqual(self.paper("before",43)["transparent_pixels"],297)
        self.assertEqual(self.paper("before",78)["transparent_pixels"],96)
        self.assertTrue(self.paper("before",78)["phase_color_failure"])
        self.assertFalse(self.paper("before",96)["phase_color_failure"])
        for f in [43,78,96]:
            self.assertEqual(self.paper("trial",f)["transparent_pixels"],0)
            self.assertFalse(self.paper("trial",f)["phase_color_failure"])

    def test_writing_and_turning_are_not_certified_reading_windows(self):
        image=np.zeros((360,640,4),"uint8")
        for f in [3,20,39,90,92,112]:
            self.assertNotIn("phase_color_failure",measure_paper(f,image))

    def test_real_broken_brush_and_lost_segment(self):
        x,y,X,Y=P["brush_floor"]["roi"]
        image=np.zeros((360,640,4),"uint8")
        for f,expected in [(52,32),(65,38),(66,None)]:
            image[y:Y,x:X]=self.samples[f"floor_{f}"]
            self.assertEqual(brush_floor(f,image)["gap"],expected)

    def test_glyph_recall_and_controls(self):
        for kind in ("white","red"):
            mask=self.samples[f"glyph_{kind}"]
            shifted=np.roll(mask,(1,2),axis=(0,1))
            self.assertGreaterEqual(min(glyph_coverage(mask,shifted)),.95)
            missing=mask.copy();missing[:,:24]=0
            self.assertLess(min(glyph_coverage(mask,missing)),P["glyph"]["minimum_quadrant_coverage"])
            self.assertEqual(glyph_coverage(mask,np.zeros_like(mask)),[0]*4)

    def test_stable_position_dropout_but_not_opaque_occluder(self):
        def obj(x):
            return {"box":[x,4,4,4],"xy":[x+1.5,5.5],"area":16}
        track=[[obj(4)],[obj(4)],[],[obj(5)],[obj(4)]]
        gaps=[e for e in events(track) if e["kind"]=="possible_one_frame_dropout"]
        self.assertEqual([e["frame"] for e in gaps],[2])
        self.assertTrue(sample_blob(gaps[0],Image.new("RGBA",(20,20))))
        self.assertFalse(sample_blob(gaps[0],Image.new("RGBA",(20,20),(55,55,55,255))))
        self.assertFalse(events([[obj(4)] for _ in range(8)]))
        self.assertEqual(runs([2,3,5,8,9,10],3),[[8,10]])

    def test_local_texture_and_real_sweat(self):
        rng=np.random.default_rng(42)
        base=np.zeros((60,60,4),"uint8");base[:,:,3]=255
        base[12:45,13:46,:3]=rng.integers(15,210,(33,33,3),dtype=np.uint8)
        bad=base.copy();bad[27:30,28:31,:3]=255
        self.assertEqual(texture_impulses(base,base,base,(16,16,43,44))["blobs"],[])
        self.assertIn([28,27,3,3,9],texture_impulses(bad,base,base,(16,16,43,44))["blobs"])
        self.assertIsNone(register_patch(np.zeros_like(base),base,(16,16,43,44)))
        for k,expected in [("drop_103",0),("drop_104",68),("drop_105",0),("drop_trial",0)]:
            arr=self.samples[k]
            self.assertEqual(deep_pixels(arr,(0,0,arr.shape[1],arr.shape[0])),expected)
        self.assertTrue(np.array_equal(self.samples["drop_104"][:,:,3],self.samples["drop_trial"][:,:,3]))


if __name__=="__main__":
    unittest.main()

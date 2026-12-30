package com.wxc.xingchen;

import android.content.Context;
import org.json.*;
import java.io.*;
import java.nio.file.Files;
import java.util.*;
import java.util.function.Consumer;
import static com.wxc.xingchen.QualityCheck.check;

final class PortableColorChecks {
    static void run(Context ctx,Consumer<String> log) throws Exception {
        SmartLook base=new SmartLook("电影日落",true,57,true,true,new double[]{-4,1,11},
            new double[]{-5,3,1},new double[]{7,6,-3},1.2);
        ProColor color=new ProColor();
        int[][] points={{0,13},{4,-36},{9,6},{23,18},{24,-7},{25,5},{29,-4},{34,11},
            {36,192},{37,27},{38,27},{39,12},{40,48},{41,21},{42,10},{43,7},{46,36}};
        for(int[] point:points) color.values[point[0]]=point[1];
        SmartLook combined=SmartLook.combining(base,color);
        check(combined!=null && combined.hasPro() && combined.strength==100 && !base.hasPro(),"compose");
        check(combined.json().getJSONArray("professional").getInt(46)==0 && color.values[46]==36,"texture local only");
        check(combined.json().getInt("version")==2 && combined.json().getInt("sourceStrength")==57,"preserve match");
        check(!combined.samePalette(base) && SmartLook.combining(combined,color)==null,"prevent nested look");
        check(Arrays.equals(combined.with(0,true,true).table(true),base.with(0,true,true).table(true)),"zero strength");
        combined=combined.with(71,true,true).named("暮色");
        SmartLook read=SmartLook.importFile(new ByteArrayInputStream(combined.fileData(false)));
        check(combined.json().toString().equals(read.json().toString()),"roundtrip");
        check(!Arrays.equals(combined.table(true),base.table(true)),"pro changes pixels");
        check(!Arrays.equals(combined.table(true),combined.table(false)),"skin protection");
        SmartLook independent=combined.with(71,false,true);
        check(!Arrays.equals(independent.table(),independent.table(false)),"grading guard independent of reference");
        ProColor off=color.copy();
        off.values[47]=1;
        SmartLook unprotected=SmartLook.combining(base.with(57,false,true),off);
        check(Arrays.equals(unprotected.table(),unprotected.table(false)),"both guards off");
        JSONObject bad=combined.json();
        bad.getJSONArray("professional").put(0,101);
        check(SmartLook.read(bad)==null,"HSL bounds");
        bad=combined.json();
        bad.getJSONArray("professional").put(44,46);
        check(SmartLook.read(bad)==null,"unshared parameters");
        check(SmartLook.read(combined.json().put("sourceStrength",120))==null,"invalid inner strength");
        check(SmartLook.read(combined.json().put("version",1))==null,"wrong version");
        try(TemporaryLibrary sandbox=new TemporaryLibrary(ctx)) {
            Library library=sandbox.library;
            Shot shot=library.sample(1);
            shot.edit.local=new LocalEdits();
            shot.edit.local.layers.add(new LocalEdits.Layer(LocalEdits.LINEAR));
            shot.edit.knobs[0]=75;shot.edit.vertical=27;
            library.save(shot);
            Edit prior=shot.edit.copy();
            check(library.applySmart(Collections.singletonList(shot),combined,false).isEmpty(),"batch");
            Edit actual=Edit.read(shot.edit.json());
            check(combined.samePalette(actual.smart),"personal look uses pro");
            actual.smart=null;
            check(prior.json().toString().equals(actual.json().toString()),"leave local, perspective, exposure");
            library.undo();
            check(shot.edit.json().toString().equals(prior.json().toString()),"undo");
        }
        File fixtures=ctx.getExternalFilesDir("fixtures");
        Files.write(new File(fixtures,"AndroidPro.json").toPath(),combined.fileData(false));
        Files.write(new File(fixtures,"AndroidPro.cube").toPath(),combined.fileData(true));
        log.accept("v2 pro export, mix, skin, validation and batch with existing local edits passed");
        File json=new File(fixtures,"iOSPro.json"),cube=new File(fixtures,"iOSPro.cube");
        if(json.isFile() && cube.isFile()) {
            SmartLook ios;
            try(InputStream input=new FileInputStream(json)) {ios=SmartLook.importFile(input);}
            try(InputStream input=new FileInputStream(cube)) {
                float[] expected=ios.table(false),actual=Films.read(input).rgb;
                check(ios.hasPro() && expected.length==actual.length,"iOS v2 table");
                double max=0;
                for(int i=0;i<actual.length;i++) max=Math.max(max,Math.abs(expected[i]-actual[i]));
                log.accept("iOS v2 "+ios.name+", "+actual.length+" RGB channels, max delta "+max);
                check(max<.000002,"iOS/Android pro color agreement");
            }
        }
    }
}

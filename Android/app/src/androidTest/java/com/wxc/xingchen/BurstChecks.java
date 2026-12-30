package com.wxc.xingchen;

import android.content.Context;
import android.graphics.*;
import java.util.*;
import java.util.function.Consumer;
import static com.wxc.xingchen.QualityCheck.check;

final class BurstChecks {
    static FrameReview item(Context ctx,int seconds,int detail,int closed,int cast,String model) {
        Shot shot = new Shot(ctx.getCacheDir(),UUID.randomUUID().toString(),"shot.jpg");
        shot.taken = seconds*1000L;
        shot.model = model;
        shot.width = 1024;
        shot.height = 1536;
        FrameReview result = new FrameReview(shot);
        result.detail = detail;
        result.people = result.checked = 1;
        result.closed = closed;
        result.signature = new int[66];
        Arrays.fill(result.signature,cast);
        return result;
    }
    private static void friendPicks(Context ctx,Consumer<String> log) {
        Shot raw = new Shot(ctx.getCacheDir(),"raw","DSC_0210.NEF");
        Shot jpg = new Shot(ctx.getCacheDir(),"jpeg","DSC_0210.JPG");
        Shot dup = new Shot(ctx.getCacheDir(),"duplicate","dsc_0210.nef");
        Shot beach = new Shot(ctx.getCacheDir(),"beach","海风 café.jpg");
        raw.stars = 4;
        raw.edit.raw[0] = 50;
        List<Shot> shots = Arrays.asList(raw,jpg,dup,beach);
        String text = FriendPicks.textFor(Arrays.asList(jpg,beach));
        check(text.equals("DSC_0210.JPG\n海风 café.jpg"),"share filenames only");
        String list="\uFEFF dsc_0210.JPG \r\nDSC_0210.NEF\n海风 cafe\u0301.jpg\nDSC_0210.jpg\n\nmissing.jpg\n../DSC_0210.JPG";
        FriendPicks.Result review = new FriendPicks.Result(list,shots);
        check(review.ids.equals(new HashSet<>(Arrays.asList("jpeg","beach"))),"unique names only");
        check(review.ambiguous.equals(Collections.singletonList("DSC_0210.NEF")),"skip ambiguous RAW");
        check(review.missing.equals(Arrays.asList("missing.jpg","../DSC_0210.JPG")),"no path guessing");
        check(new FriendPicks.Result(list,Arrays.asList(raw,jpg)).ids.contains("raw"),"filter by visible shots");
        check(new FriendPicks.Result(text,shots).ids.equals(review.ids),"read copy");
        check(new FriendPicks.Result("DSC_0210",shots).ids.isEmpty(),"no automatic extension");
        check(raw.stars==4 && raw.edit.raw[0]==50,"ratings and RAW unchanged");
        boolean duplicate=false,unsafe=false,empty=false,huge=false;
        try {FriendPicks.textFor(shots);} catch(IllegalArgumentException expected) {duplicate=true;}
        raw.name="a.jpg\nb.jpg";
        try {FriendPicks.textFor(Collections.singletonList(raw));} catch(IllegalArgumentException expected) {unsafe=true;}
        try {new FriendPicks.Result(" \n ",shots);} catch(IllegalArgumentException expected) {empty=true;}
        try {new FriendPicks.Result(new String(new char[65_537]),shots);} catch(IllegalArgumentException expected) {huge=true;}
        check(duplicate && unsafe && empty && huge,"reject invalid lists");
        log.accept("Friend picks: exact names, duplicate scope, RAW pairs, unsafe input and roundtrip passed");
    }

    static void run(Context ctx,Consumer<String> log) throws Exception {
        friendPicks(ctx,log);
        FrameReview winner = item(ctx,102,70,0,0,"Z");
        List<FrameReview> frames = Arrays.asList(item(ctx,100,90,1,0,"Z"),winner,item(ctx,101,35,0,0,"Z"),
            item(ctx,103,89,0,50,"Z"),item(ctx,104,85,0,50,"D"),item(ctx,170,50,0,0,"Z"),
            item(ctx,0,99,0,0,"Z"),item(ctx,0,97,0,0,"Z"),new FrameReview(item(ctx,171,99,0,0,"Z").shot));
        List<List<FrameReview>> groups = FrameReview.groups(frames,false);
        check(groups.size()==7 && groups.get(0).size()==3,"burst isolation");
        check(FrameReview.suggestions(groups).equals(Collections.singleton(winner.shot.id)),"closed eyes penalty");
        List<List<FrameReview>> manual = FrameReview.groups(frames,true);
        check(manual.size()==1 && manual.get(0).get(0)==frames.get(6),"manual compare");
        check(FrameReview.suggestions(FrameReview.groups(frames.subList(7,9),true)).isEmpty(),"one unreadable");
        check(FrameReview.suggestions(FrameReview.groups(frames.subList(0,1),true)).isEmpty(),"single frame");
        List<FrameReview> unknown = Arrays.asList(item(ctx,101,80,0,0," "),item(ctx,102,60,0,0," "));
        check(FrameReview.groups(unknown,false).size()==2 && FrameReview.groups(unknown,true).size()==1,"unknown model");
        FrameReview turned = item(ctx,103,65,0,0,"Z");
        turned.shot.direction=6;
        List<FrameReview> pair = Arrays.asList(turned,winner);
        check(FrameReview.groups(pair,false).size()==2,"different effective orientation");
        turned.shot.width=1536;
        turned.shot.height=1024;
        check(FrameReview.groups(pair,false).size()==1,"same visible ratio after EXIF orientation");
        List<FrameReview> continuous = new ArrayList<>();
        for (int i=0;i<12;i++) continuous.add(item(ctx,100+i*2,60,0,0,"Z"));
        check(FrameReview.groups(continuous,false).get(0).size()==11,"20 second maximum group duration");
        log.accept("Auto/manual grouping, timestamp, missing model, orientation, dissimilar frames, closed eyes and unreadable frames passed");
        SceneVision.Face eyes = new SceneVision.Face(new RectF(0,0,80,80),1f,0f);
        eyes.points = new float[468*2];
        eyes.points[2*133] = eyes.points[2*263] = 16;
        check(Boolean.TRUE.equals(eyes.closed()),"closed lids");
        eyes.points[2*133] = 4;
        check(eyes.closed()==null,"small faces unknown");
        try (SceneVision vision = new SceneVision(ctx)) {
            Bitmap source = PrecisionChecks.sample(ctx,1);
            Bitmap blur = Bitmap.createScaledBitmap(Bitmap.createScaledBitmap(source,31,46,true),
                source.getWidth(),source.getHeight(),true);
            FrameReview a = FrameReview.measure(winner.shot,source,vision);
            FrameReview b = FrameReview.measure(winner.shot,blur,vision);
            log.accept("Portrait detail "+a.detail+" defocused "+b.detail);
            check(a.detail>b.detail && a.checked>0 && a.closed==0,"sharp vs defocused portrait");
        }
    }
}

package com.wxc.xingchen;

import android.content.Context;
import android.graphics.Bitmap;
import android.net.Uri;
import java.io.*;
import java.nio.file.Files;
import java.util.*;
import java.util.function.Consumer;
import static com.wxc.xingchen.QualityCheck.check;

final class MovieChecks {
    static void run(Context ctx,Consumer<String> log) throws Exception {
        File input=new File(ctx.getExternalFilesDir("fixtures"),"Clip.mp4");
        check(input.length()>0,"Clip.mp4 fixture");
        File folder=new File(ctx.getCacheDir(),UUID.randomUUID().toString());
        MovieStore store=new MovieStore(folder);
        Uri saved=null;
        try {
            try(InputStream data=new FileInputStream(input)) {
                check(store.receive(data,"Clip.mp4","",()->false),"video import");
            }
            try(InputStream data=new FileInputStream(input)) {
                check(!store.receive(data,"copy.mov","card",()->false),"duplicate video");
            }
            MovieStore reopened=new MovieStore(folder);
            check(reopened.load()==0 && reopened.all().size()==1 && reopened.imported("card",input.length()),"video reload");
            MovieStore.Clip clip=reopened.all().get(0);
            check(Arrays.equals(Files.readAllBytes(input.toPath()),Files.readAllBytes(clip.file.toPath())),"original retained");
            Files.write(clip.file.toPath(),new byte[]{0});
            try(InputStream data=new FileInputStream(input)) {
                check(reopened.receive(data,"new.mp4","card",()->false),"repair shortened movie");
                check(reopened.imported("card",input.length()),"restored movie length");
            }
            Files.delete(clip.file.toPath());
            reopened=new MovieStore(folder);
            reopened.load();
            try(InputStream data=new FileInputStream(input)) {
                check(reopened.receive(data,"another.mp4","card2",()->false),"repair missing movie");
                check(reopened.imported("card2",input.length()) && reopened.all().size()==1,"move to existing movie record");
                MovieStore.Clip repaired=reopened.get(clip.id);
                check(clip.added==repaired.added && clip.name.equals(repaired.name),"keep original movie metadata");
                clip=repaired;
            }
            Bitmap cover=clip.poster();
            check(cover!=null && clip.duration>0,"movie poster");
            log.accept("Decoded "+cover.getWidth()+"x"+cover.getHeight()+" preview, "+clip.duration+" ms, "+clip.file.length()+" bytes");
            try {store.receive(new ByteArrayInputStream(new byte[]{4,1,2}),"bad.mp4","",()->false);throw new AssertionError("corrupt video");}
            catch (IOException expected) {check(store.all().size()==1,"bad video isolated");}
            try(InputStream data=new FileInputStream(input)) {
                try {store.receive(data,"file.mp4","",()->true);throw new AssertionError("cancel");}
                catch(InterruptedIOException expected) {check(folder.listFiles().length==2,"clean interrupted video");}
            }
            saved=MovieStore.save(ctx,clip,()->false);
            try(InputStream video=ctx.getContentResolver().openInputStream(saved);
                ByteArrayOutputStream buf=new ByteArrayOutputStream()) {
                Library.copy(video,buf,32*1024*1024);
                check(Arrays.equals(buf.toByteArray(),Files.readAllBytes(input.toPath())),"identical exported bytes");
            }
            reopened.remove(clip);
            check(reopened.all().isEmpty() && !clip.file.exists() && input.exists(),"removed only library copy");
            File partial=new File(folder,"camera.part");
            Files.copy(input.toPath(),partial.toPath());
            try {
                reopened.receiveDownload(partial,"CLIP.MP4","card2",()->true);
                throw new AssertionError("canceled movie staging");
            } catch(InterruptedIOException expected) {
                check(partial.length()==input.length() && reopened.all().isEmpty(),"retain completed download");
            }
            check(reopened.receiveDownload(partial,"CLIP.MP4","card2",()->false) && !partial.exists(),"move into library");
            check(reopened.imported("card2",input.length()) && input.isFile(),"PTP video reference");
            Ptp.Photo file=new Ptp.Photo(2,"Test.MOV","",3200000000L,"camera");
            check(file.movie && file.matches(0) && !file.matches(1) && !file.matches(2) && file.matches(3),"card filter");
            Ptp.Photo jpeg=new Ptp.Photo(3,"FRAME.JPG","",500,"camera");
            Ptp.Photo tiff=new Ptp.Photo(4,"FRAME.TIFF","",600,"camera");
            check(!file.receives(0) && file.receives(3) && !file.receives(2),"auto transfer stays photo only");
            check(jpeg.receives(0) && jpeg.receives(2) && !jpeg.receives(3) && !tiff.matches(2),"JPEG HEIF filter");
            List<Ptp.Photo> loaded=Arrays.asList(file,jpeg);
            Set<String> picked=new HashSet<>(Arrays.asList(file.key,jpeg.key));
            Devices.CardSelection selection=new Devices.CardSelection(loaded,Collections.singletonList(jpeg),picked);
            check(selection.files.equals(loaded) && selection.hidden==1 && selection.allVisible,"selection across filters");
            selection.toggleVisible(picked);
            check(picked.equals(Collections.singleton(file.key)),"deselect only visible");
            new Devices.CardSelection(loaded,Collections.singletonList(jpeg),picked).toggleVisible(picked);
            check(picked.size()==2,"add visible while keeping earlier choices");
            log.accept("Video import, duplicates, playback, cancellation, MediaStore, mixed selection and automatic transfer filters passed");
        } finally {
            if(saved!=null) ctx.getContentResolver().delete(saved,null,null);
            File[] files=folder.listFiles();
            if(files!=null) for(File file:files) file.delete();
            folder.delete();
        }
    }
}

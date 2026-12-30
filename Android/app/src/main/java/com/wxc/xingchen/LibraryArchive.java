package com.wxc.xingchen;

import android.content.SharedPreferences;
import org.json.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.*;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import static com.wxc.xingchen.ArchiveValidation.*;

// 仅备份图库对象和两类用户预设。凭据、相机连接、任务及缩略图均不在清单内。
final class LibraryArchive {
    private static final byte[] MAGIC="XINGCHEN-ANDROID-1\n".getBytes(StandardCharsets.US_ASCII);
    private static final int LIMIT=64*1024*1024;
    private final Library library;
    private final Films films;
    private final SharedPreferences prefs;
    private final BooleanSupplier canceled;
    private final Consumer<String> progress;
    private final byte[] buffer=new byte[512*1024];

    LibraryArchive(Library library,Films films,SharedPreferences prefs,BooleanSupplier canceled,Consumer<String> progress) {
        this.library=library;
        this.films=films;
        this.prefs=prefs;
        this.canceled=canceled;
        this.progress=progress;
    }

    private void checkpoint() throws InterruptedIOException {
        if(canceled.getAsBoolean()) throw new InterruptedIOException("已停止，未更改图库");
    }
    private String copy(InputStream input,OutputStream output,long bytes,String title) throws IOException {
        MessageDigest sha=Library.digester();
        long remaining=bytes;
        int last=-1;
        while(remaining>0) {
            checkpoint();
            int n=input.read(buffer,0,(int)Math.min(remaining,buffer.length));
            if(n<=0) throw new EOFException("备份或原件不完整");
            sha.update(buffer,0,n);
            if(output!=null) output.write(buffer,0,n);
            remaining-=n;
            int percent=(int)((bytes-remaining)*100/bytes);
            if(!title.isEmpty() && last!=percent) {progress.accept(title+" · "+percent+"%");last=percent;}
        }
        return Library.hex(sha.digest());
    }
    private long size(File file,long maximum) throws IOException {
        if(!file.isFile() || Files.isSymbolicLink(file.toPath()) || file.length()<1 || file.length()>maximum)
            throw new IOException("原件缺失或长度不符");
        return file.length();
    }
    private String digest(File file) throws IOException {
        try(FileInputStream in=new FileInputStream(file)) {return copy(in,null,size(file,25L*1024*1024),"");}
    }

    void write(OutputStream stream) throws Exception {
        checkpoint();
        List<File> files=new ArrayList<>();
        JSONArray items=new JSONArray(), smart=new JSONArray();
        JSONObject presets=new JSONObject();
        Set<String> cubes=new LinkedHashSet<>(films.custom());
        for(String key:cubes) {
            checkpoint();
            File file=new File(films.folder,cube(key)+".cube");
            long bytes=size(file,25L*1024*1024);
            try(InputStream lut=new FileInputStream(file)) {Films.read(lut);}
            items.put(new JSONObject().put("kind","lut").put("name",key).put("id",digest(file)).put("bytes",bytes));
            files.add(file);
        }
        for(Shot p:library.all()) {
            checkpoint();
            JSONObject metadata;
            synchronized(library) {
                photo(p);
                name(p.name);
                metadata=p.json();
                edit(p.edit,metadata.getJSONObject("edit"),films,cubes);
            }
            items.put(new JSONObject().put("kind","photo").put("data",metadata)
                .put("id",id(p.id)).put("bytes",size(p.file,Library.MAX_BYTES)));
            files.add(p.file);
        }
        for(MovieStore.Clip clip:library.movies.all()) {
            name(clip.name);
            items.put(new JSONObject().put("kind","video").put("data",clip.json())
                .put("id",id(clip.id)).put("bytes",size(clip.file,1L<<40)));
            files.add(clip.file);
        }
        for(Map.Entry<String,?> entry:prefs.getAll().entrySet()) {
            String key=entry.getKey();
            if(!key.startsWith("look-") || !(entry.getValue() instanceof String)) continue;
            JSONObject data=new JSONObject((String)entry.getValue());
            Edit look=Edit.read(data);
            edit(look,data,films,cubes);
            presets.put(key.substring(5),look.json());
        }
        for(SmartLook look:new SmartShelf(prefs).all()) smart.put(look.json());
        byte[] header=new JSONObject().put("version",1).put("items",items).put("presets",presets)
            .put("smart",smart).toString().getBytes(StandardCharsets.UTF_8);
        if(header.length>LIMIT) throw new IOException("编辑记录超过 64 MB，请分批导出成片或原件");
        DataOutputStream out=new DataOutputStream(stream);
        out.write(MAGIC);
        out.writeLong(header.length);
        out.write(Library.digester().digest(header));
        out.write(header);
        for(int i=0;i<files.size();i++) {
            checkpoint();
            JSONObject item=items.getJSONObject(i);
            try(InputStream input=new FileInputStream(files.get(i))) {
                String hash=copy(input,out,item.getLong("bytes"),"备份 "+(i+1)+" / "+files.size());
                if(input.read()!=-1 || !hash.equals(item.getString("id"))) throw new IOException("原件已变化，请检查后重试");
            }
        }
        checkpoint();
        out.flush();
    }

    private JSONObject read(DataInputStream in) throws Exception {
        byte[] tag=new byte[MAGIC.length];
        in.readFully(tag);
        if(!Arrays.equals(tag,MAGIC)) throw new IOException("请选择星辰 Android 版创建的图库备份");
        long length=in.readLong();
        require(length>0 && length<=LIMIT);
        byte[] expected=new byte[32], data=new byte[(int)length];
        in.readFully(expected);
        checkpoint();
        in.readFully(data);
        if(!MessageDigest.isEqual(expected,Library.digester().digest(data))) throw new IOException("清单校验失败");
        JSONObject header=parse(new String(data,StandardCharsets.UTF_8));
        require(header.getInt("version")==1);
        return header;
    }

    String restore(InputStream stream) throws Exception {
        checkpoint();
        DataInputStream input=new DataInputStream(stream);
        JSONObject header=read(input);
        File folder=Files.createTempDirectory(library.inbox.toPath(),"restore-").toFile();
        boolean committed=false;
        try {
            Restore batch=new Restore(folder);
            batch.verify(input,header);
            if(input.read()!=-1) throw new IOException("备份包含多余内容");
            checkpoint();
            progress.accept("正在合并图库…");
            String report=batch.install();
            committed=true;
            return report;
        } catch(EOFException error) {throw new IOException("备份已截断，未更改图库",error);}
        finally { discardStaging(folder, committed); }
    }

    static void discardStaging(File folder, boolean committed) {
        // 回退也可能遇到存储错误。此时 .previous 是原有文件唯一的副本，不能随临时数据清除。
        File[] entries=folder.listFiles();
        if(entries!=null) for(File file:entries) {
            if(committed || !file.getName().endsWith(".previous")) file.delete();
        }
        folder.delete();
    }

    private final class Restore {
        final File folder;
        final Map<String,File> luts=new LinkedHashMap<>();
        final Map<String,String> lutNames=new HashMap<>();
        final List<Shot> photos=new ArrayList<>();
        final List<MovieStore.Clip> videos=new ArrayList<>();
        final List<SmartLook> smart=new ArrayList<>();
        final Map<String,Edit> presets=new LinkedHashMap<>();

        Restore(File folder) {this.folder=folder;}

        void verify(DataInputStream input,JSONObject header) throws Exception {
            JSONArray items=header.getJSONArray("items");
            require(items.length()<=200000);
            long total=0;
            Set<String> unique=new HashSet<>(), keys=new HashSet<>();
            for(int i=0;i<items.length();i++) {
                JSONObject item=items.getJSONObject(i);
                String kind=item.getString("kind"),hash=id(item.getString("id"));
                long bytes=item.getLong("bytes");
                require(bytes>0 && bytes<=1L<<40);
                if("lut".equals(kind)) {
                    require(bytes<=25L*1024*1024 && keys.add(cube(item.getString("name"))));
                } else {
                    require(("photo".equals(kind) && bytes<=Library.MAX_BYTES || "video".equals(kind)) &&
                        unique.add(hash) && item.getJSONObject("data").getString("id").equals(hash));
                }
                total+=bytes;
            }
            if(total>folder.getUsableSpace()) throw new IOException("恢复空间不足，需至少 "+MovieStore.sizeLabel(total));
            for(int i=0;i<items.length();i++) {
                checkpoint();
                JSONObject item=items.getJSONObject(i);
                String kind=item.getString("kind"),hash=item.getString("id");
                File tmp=new File(folder,i+".tmp");
                try(OutputStream output=new FileOutputStream(tmp)) {
                    String actual=copy(input,output,item.getLong("bytes"),"校验 "+(i+1)+" / "+items.length());
                    if(!hash.equals(actual)) throw new IOException("原件校验失败，未更改图库");
                }
                if("lut".equals(kind)) {
                    try(InputStream file=new FileInputStream(tmp)) {Films.read(file);}
                    String key=item.getString("name");
                    String dest=key;
                    // 同名不同内容的 LUT 另存并改写本次恢复的引用，不改变旧照片的颜色。
                    // 重复恢复时也检查上次生成的名称，避免每次都增加一份副本。
                    for(int n=2;;n++) {
                        File current=new File(films.folder,dest+".cube");
                        if(!films.builtIn(dest) && !luts.containsKey(dest) && (dest.equals(key) || !keys.contains(dest))) {
                            if(!current.exists()) {luts.put(dest,tmp);break;}
                            if(hash.equals(digest(current))) break;
                        }
                        if(n>20000) throw new IOException("同名 LUT 过多");
                        dest=key.substring(0,Math.min(key.length(),60))+" "+n;
                    }
                    lutNames.put(key,dest);
                    continue;
                }
                JSONObject data=item.getJSONObject("data");
                String title=name(data.getString("name"));
                if("photo".equals(kind)) {
                    Shot p=Shot.read(folder,data);
                    photo(p);
                    edit(p.edit,data.getJSONObject("edit"),films,keys);
                    require(tmp.renameTo(p.file));
                    Shot actual=new Shot(folder,hash,title);
                    Library.metadata(p.file,actual);
                    require(p.raw==actual.raw && p.width==actual.width && p.height==actual.height);
                    p.mime=actual.mime;
                    if(library.get(p.id)==null) Library.createThumbnail(p);
                    photos.add(p);
                } else {
                    long duration=MovieStore.duration(tmp);
                    require(MovieStore.accepts(title) && duration>0 && duration==data.getLong("duration"));
                    MovieStore.Clip movie=new MovieStore.Clip(folder,hash,title,data.optString("remote"),duration,data.getLong("added"));
                    require(tmp.renameTo(movie.file));
                    videos.add(movie);
                }
            }
            JSONObject saved=header.getJSONObject("presets");
            JSONArray personal=header.getJSONArray("smart");
            require(saved.length()+personal.length()<=20000);
            for(Iterator<String> it=saved.keys();it.hasNext();) {
                String key=it.next();
                require(key.length()<=4096 && !key.trim().isEmpty());
                JSONObject data=saved.getJSONObject(key);
                Edit look=Edit.read(data);
                edit(look,data,films,keys);
                presets.put("look-"+key,look);
            }
            Set<String> titles=new HashSet<>();
            for(int i=0;i<personal.length();i++) {
                SmartLook item=SmartLook.read(personal.getJSONObject(i));
                require(item!=null && titles.add(item.name));
                smart.add(item);
            }
            for(Edit e:presets.values()) e.film=lutNames.getOrDefault(e.film,e.film);
            for(Shot p:photos) p.edit.film=lutNames.getOrDefault(p.edit.film,p.edit.film);
        }

        // 文件已在独立目录完成解码、校验和缩略图生成。只在提交阶段串行更新当前索引。
        String install() throws Exception {
            synchronized(library) {
                synchronized(library.movies) {
                    synchronized(films) {return merge();}
                }
            }
        }
        // 截断副本保留到事务结束，避免后续照片或偏好写入失败时丢失原记录。
        final Map<File,File> repairs=new LinkedHashMap<>();
        private boolean repair(File dest,File source) throws IOException {
            File old=new File(folder,dest.getName()+".previous");
            if(!Library.repair(dest,source,old)) return false;
            repairs.put(dest,old);
            return true;
        }

        private String merge() throws Exception {
            List<Shot> inserted=new ArrayList<>();
            List<MovieStore.Clip> moved=new ArrayList<>();
            List<Shot> fixedPhotos=new ArrayList<>();
            List<MovieStore.Clip> fixedVideos=new ArrayList<>();
            List<File> cubes=new ArrayList<>();
            Set<String> newKeys=new HashSet<>();
            String previous=prefs.getString(SmartShelf.KEY,null);
            JSONArray looks=new JSONArray();
            Set<String> titles=new HashSet<>();
            for(SmartLook item:new SmartShelf(prefs).all()) {looks.put(item.json());titles.add(item.name);}
            int count=0;
            for(SmartLook item:smart) if(titles.add(item.name)) {looks.put(item.json());count++;}
            SharedPreferences.Editor editor=prefs.edit();
            if(count>0) editor.putString(SmartShelf.KEY,looks.toString());
            for(Map.Entry<String,Edit> entry:presets.entrySet()) if(!prefs.contains(entry.getKey())) {
                newKeys.add(entry.getKey());
                editor.putString(entry.getKey(),entry.getValue().json().toString());
            }
            boolean keep=false, saving=false;
            try {
                for(Map.Entry<String,File> pair:luts.entrySet()) {
                    checkpoint();
                    File to=new File(films.folder,pair.getKey()+".cube");
                    if(to.exists() || !pair.getValue().renameTo(to)) throw new IOException("无法安装 LUT");
                    cubes.add(to);
                }
                for(Shot temp:photos) {
                    checkpoint();
                    Shot old=library.recoverable(temp.id);
                    if(old!=null) {
                        if(repair(old.file,temp.file)) fixedPhotos.add(old);
                        continue;
                    }
                    Shot shot=Shot.read(library.root,temp.json());
                    if(shot.thumb.exists()) throw new IOException("图库已有同名文件，未覆盖");
                    if(library.insert(shot,temp.file,temp.thumb)==shot) inserted.add(shot);
                }
                for(MovieStore.Clip temp:videos) {
                    checkpoint();
                    MovieStore.Clip old=library.movies.recoverable(temp.id);
                    if(old!=null) {
                        if(repair(old.file,temp.file)) fixedVideos.add(old);
                        continue;
                    }
                    MovieStore.Clip clip=new MovieStore.Clip(library.movies.root,temp.id,temp.name,temp.remote,temp.duration,temp.added);
                    File record=new File(library.movies.root,clip.id+".json");
                    if(record.exists() || new File(record+".bak").exists()) throw new IOException("视频记录已存在，未覆盖");
                    if(library.movies.insert(clip,temp.file)) moved.add(clip);
                }
                checkpoint();
                saving=count>0 || !newKeys.isEmpty();
                if(saving && !editor.commit()) throw new IOException("无法保存个人滤镜");
                for(Shot photo:fixedPhotos) library.relink(photo);
                for(MovieStore.Clip clip:fixedVideos) library.movies.relink(clip);
                keep=true;
                int added=count+newKeys.size();
                int skip=photos.size()+videos.size()+smart.size()+presets.size()-inserted.size()-moved.size()-added-repairs.size();
                String fixed=repairs.isEmpty() ? "" : "补全原件 "+repairs.size()+" 个。";
                return "恢复照片 "+inserted.size()+" 张、视频 "+moved.size()+" 个、滤镜与预设 "+added+
                    " 个、LUT "+cubes.size()+" 个。"+fixed+"跳过已有项目 "+skip+" 个。";
            } finally {
                if(!keep) {
                    if(saving) {
                        SharedPreferences.Editor undo=prefs.edit().putString(SmartShelf.KEY,previous);
                        for(String key:newKeys) undo.remove(key);
                        undo.commit();
                    }
                    for(Shot shot:inserted) try {library.remove(shot);} catch(IOException ignored) {}
                    for(MovieStore.Clip clip:moved) try {library.movies.remove(clip);} catch(IOException ignored) {}
                    for(File file:cubes) file.delete();
                    boolean rolledBack = true;
                    for(Map.Entry<File,File> pair:repairs.entrySet()) {
                        if(pair.getValue().exists()) rolledBack &= pair.getValue().renameTo(pair.getKey());
                        else rolledBack &= pair.getKey().delete();
                    }
                    if(!rolledBack) throw new IOException("恢复中断，部分文件未能还原，已保留旧副本。请检查存储空间");
                }
            }
        }
    }
}

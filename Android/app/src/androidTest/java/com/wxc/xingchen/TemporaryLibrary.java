package com.wxc.xingchen;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.SharedPreferences;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.util.UUID;

// 独立文件夹与偏好，测试不访问现有图库。
final class TemporaryLibrary extends ContextWrapper implements AutoCloseable {
    private final String name="library-test-"+UUID.randomUUID();
    private final File files;
    final Library library;

    TemporaryLibrary(Context base) throws IOException {
        super(base);
        files=new File(base.getCacheDir(),name);
        if(!files.mkdir()) throw new IOException("无法创建独立测试目录");
        library=new Library(this);
    }
    @Override public Context getApplicationContext() {return this;}
    @Override public File getFilesDir() {return files;}
    @Override public File getCacheDir() {return files;}
    @Override public SharedPreferences getSharedPreferences(String key,int mode) {
        return getBaseContext().getSharedPreferences(name,Context.MODE_PRIVATE);
    }

    @Override public void close() {
        getBaseContext().deleteSharedPreferences(name);
        clear(files);
    }
    private void clear(File path) {
        File[] children=Files.isSymbolicLink(path.toPath())?null:path.listFiles();
        if(children!=null) for(File child:children) clear(child);
        path.delete();
    }
}

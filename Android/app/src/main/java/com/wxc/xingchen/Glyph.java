package com.wxc.xingchen;

import android.content.Context;
import android.graphics.*;
import android.view.View;

/** A single stroke family for the camera, library and editing tools. */
final class Glyph extends View {
    private final Paint pen=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final String key;
    private final float edge;
    private Canvas c;
    Glyph(Context ctx,String key,int color,float size) {
        super(ctx);
        this.key=key;
        edge=Ui.dp(size);
        pen.setColor(color);
        pen.setStrokeCap(Paint.Cap.ROUND); pen.setStrokeJoin(Paint.Join.ROUND);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }
    private void poly(float... values) {
        Path shape=new Path();
        shape.moveTo(values[0],values[1]);
        for(int i=2;i<values.length;i+=2) shape.lineTo(values[i],values[i+1]);
        c.drawPath(shape,pen);
    }
    private void circle(float x,float y,float r) { c.drawCircle(x,y,r,pen); }
    private void rect(float l,float t,float r,float b,float radius) { c.drawRoundRect(l,t,r,b,radius,radius,pen); }
    private void arc(float x,float y,float r,float a,float b) { c.drawArc(x-r,y-r,x+r,y+r,a,b,false,pen); }
    private void dot(float x,float y,float r) {
        pen.setStyle(Paint.Style.FILL); circle(x,y,r); pen.setStyle(Paint.Style.STROKE);
    }
    private void picture() {
        rect(3,5,21,19,3);
        poly(4,16,9,11,14,16,17,13,21,17); circle(15.5f,9.2f,1.3f);
    }
    private void heart() {
        Path p=new Path();
        p.moveTo(12,21); p.cubicTo(9,18,2,14,2,8.5f); p.cubicTo(2,3,8,1,12,6.7f);
        p.cubicTo(16,1,22,3,22,8.5f); p.cubicTo(22,14,15,18,12,21);
        if(key.equals("liked")) pen.setStyle(Paint.Style.FILL);
        c.drawPath(p,pen);
    }
    @Override protected void onDraw(Canvas canvas) {
        c=canvas;
        float z=Math.min(edge,Math.min(getWidth(),getHeight()))/24f;
        c.save();
        c.translate(getWidth()/2f-12*z,getHeight()/2f-12*z);
        c.scale(z,z);
        pen.setStyle(Paint.Style.STROKE);
        pen.setStrokeWidth(1.75f);
        switch(key) {
            case "brand": case "raw":
                pen.setStrokeWidth(key.equals("brand")?2.05f:1.65f);
                circle(12,12,9.9f);
                for(int i=0;i<6;i++) { poly(12,2.1f,17.4f,11.45f); c.rotate(60,12,12); }
                break;
            case "download": poly(12,3,12,16,6,10); poly(12,16,18,10); poly(4,17,4,20,20,20,20,17); break;
            case "upload": poly(12,16,12,3,6,9); poly(12,3,18,9); poly(4,14,4,20,20,20,20,14); break;
            case "gear":
                circle(12,12,3.3f);
                Path gear=new Path();
                for(int i=0;i<=32;i++) {
                    double a=(i-.5)*Math.PI/16;
                    float r=(i%4<2)?10:7.8f;
                    float x=12+(float)Math.cos(a)*r,y=12+(float)Math.sin(a)*r;
                    if(i==0) gear.moveTo(x,y); else gear.lineTo(x,y);
                }
                c.drawPath(gear,pen); break;
            case "camera":
                poly(4,6,7,6,9,3,15,3,17,6,20,6,22,8,22,18,20,20,4,20,2,18,2,8,4,6);
                circle(12,12.7f,4.1f); dot(18.5f,9,1); break;
            case "grid":
                for(int i=0;i<4;i++) {rect(5,3,10,10,1); c.rotate(90,12,12);} break;
            case "card":
                poly(5,8,10,2,18,2,19,3,19,21,5,21,5,8); poly(8,8,10,6);
                for(int i=0;i<2;i++) poly(13+i*3,5,13+i*3,8); break;
            case "photos":
                poly(3,15,1,5,16,2,16.5f,4); c.translate(2,2.5f); c.scale(.94f,.94f); picture(); break;
            case "image": picture(); break;
            case "focus": case "scan":
                for(int i=0;i<4;i++) { poly(3,8,3,4,4,3,8,3); c.rotate(90,12,12); }
                if(key.equals("scan")) circle(12,12,2.8f);
                break;
            case "bolt": poly(14,2,4,14,11,14,10,22,20,10,13,10,14,2); break;
            case "link":
                c.rotate(-45,12,12); poly(9,7,6,7); arc(6,12,5,90,180); poly(6,17,9,17);
                poly(15,7,18,7); arc(18,12,5,270,180); poly(15,17,18,17); poly(8,12,16,12); break;
            case "wifi": arc(12,20,15,-134,88); arc(12,20,10,-134,88); arc(12,20,5,-134,88); dot(12,20,1.4f); break;
            case "bt": poly(5,6,17,17,11,22,11,2,17,7,5,18); break;
            case "plus": poly(4,12,20,12); poly(12,4,12,20); break;
            case "minus": poly(4,12,20,12); break;
            case "check": poly(4,12,10,18,20,6); break;
            case "done": circle(12,12,10); poly(7,12,11,16,17,9); break;
            case "back": poly(15.5f,4,7.5f,12,15.5f,20); break;
            case "next": poly(9,5,16,12,9,19); break;
            case "close": poly(5,5,19,19); poly(19,5,5,19); break;
            case "undo": case "redo":
                if(key.equals("redo")) { c.translate(24,0); c.scale(-1,1); }
                poly(8,3,2.8f,8.5f,8,14); poly(3,8.5f,15,8.5f); arc(15,14,5.5f,-90,180); poly(15,19.5f,11,19.5f); break;
            case "more": circle(12,12,10); dot(7.5f,12,1.15f);dot(12,12,1.15f);dot(16.5f,12,1.15f);break;
            case "heart": case "liked": heart(); break;
            case "info": circle(12,12,9.5f); dot(12,7.5f,1.25f); poly(11,11,12,11,12,17);break;
            case "zoom": poly(3,9,3,3,9,3);poly(3,3,9,9);poly(15,15,21,21,21,15);poly(15,21,21,21);break;
            case "filters":
                for(int i=0;i<3;i++) { circle(12,8,5.4f); c.rotate(120,12,13); } break;
            case "tune":
                for(int i=0;i<3;i++) {
                    int x=i%2==0?15:8, y=5+i*7;
                    poly(2,y,x-2,y);poly(x+2,y,22,y);rect(x-2.5f,y-1.7f,x+2.5f,y+1.7f,1.7f);
                } break;
            case "crop": poly(2,7,16,7,16,22);poly(7,2,7,17,22,17);poly(7,17,16,7); break;
            case "frame": rect(3,3,21,21,2); rect(6.3f,6.3f,17.7f,17.7f,1);break;
            case "mark":
                Path a=new Path();
                a.moveTo(2,18); a.cubicTo(9,12,15,1,9,4); a.cubicTo(6,6,3,16,8,16);
                a.cubicTo(11,16,12,8,11,14); a.cubicTo(12,16,17,10,21,14); c.drawPath(a,pen);
                poly(7,20,20,19);poly(16,10,20,4,22,5,18,10);break;
            case "auto":
                poly(3,6,6,3,21,18,18,21,3,6);poly(7,10,10,7);
                poly(17,2,17,8);poly(14,5,20,5);poly(6,14,6,19);poly(3.5f,16.5f,8.5f,16.5f);break;
            case "rotate": poly(3,9,3,4,8,4);arc(12,12,9.5f,-144,215);rect(4,10,14,20,1.5f);break;
            case "flip": poly(2,18,9,6,9,18,2,18);poly(15,6,15,18,22,18,15,6);poly(12,3,12,21);break;
            case "trash": poly(3,6,21,6);poly(9,6,9,3,15,3,15,6);poly(5,6,6,21,18,21,19,6);poly(10,10,10,17);poly(14,10,14,17);break;
            case "bookmark": poly(5,3,19,3,19,21,12,16,5,21,5,3); break;
            case "pause": poly(8,5,8,19);poly(16,5,16,19);break;
            case "play": poly(6,3,20,12,6,21,6,3);break;
            case "folder": poly(2,5,10,5,12,8,22,8,22,20,2,20,2,5);break;
            case "timer": circle(12,13,8.5f);poly(9,2,15,2);poly(12,7,12,13,16,15);break;
            case "refresh": arc(12,12,9,-64,290);poly(5,2,5,8,11,8);break;
            case "star": poly(12,2,15,9,22,9,16.5f,14,18.5f,21,12,17,5.5f,21,7.5f,14,2,9,9,9,12,2); break;
            case "hist": poly(3,20,3,15,6,12,8,17,11,5,13,9,16,3,19,15,21,13,21,20,3,20);break;
            default: circle(12,12,9);dot(12,12,2);
        }
        c.restore(); c=null;
    }
}

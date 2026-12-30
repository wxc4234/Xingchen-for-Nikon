import SwiftUI

struct LivePreview: View {
    let grid: Bool
    let histogram: Bool
    let busy: String?
    @EnvironmentObject private var camera: CameraStore

    var body: some View {
        ZStack {
            Color.black
            if let image = camera.frame {
                Image(uiImage:image).resizable().scaledToFit()
                    .overlay {
                        GeometryReader { geo in
                            let size = geo.size
                            ZStack {
                                if grid {
                                    Path { path in
                                        for i in 1...2 {
                                            let x = size.width*CGFloat(i)/3, y = size.height*CGFloat(i)/3
                                            path.move(to:CGPoint(x:x,y:0))
                                            path.addLine(to:CGPoint(x:x,y:size.height))
                                            path.move(to:CGPoint(x:0,y:y))
                                            path.addLine(to:CGPoint(x:size.width,y:y))
                                        }
                                    }.stroke(.white.opacity(0.48),lineWidth:0.7)
                                }
                                if let point = camera.focusPoint {
                                    RoundedRectangle(cornerRadius:5).stroke(Color.gold,lineWidth:2)
                                        .frame(width:45,height:40)
                                        .position(x:size.width*point.x,y:size.height*point.y)
                                }
                            }
                            .frame(width:size.width,height:size.height)
                            .clipped().contentShape(Rectangle())
                            .onTapGesture { point in
                                guard busy == nil, size.width>0, size.height>0 else { return }
                                camera.focus(at:CGPoint(x:point.x/size.width,y:point.y/size.height))
                            }
                        }
                    }
                    .accessibilityLabel("相机取景画面")
                    .accessibilityIdentifier("live-feed")
            } else if camera.live { ProgressView() }
            else {
                Button { camera.startLive() } label: {
                    VStack(spacing:10) {
                        Image(systemName:"viewfinder").font(.largeTitle).foregroundStyle(Color.subtle)
                        Text(camera.info?.live == true ? "点此开启实时取景" : "当前会话未开放实时取景").smallCaption()
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                }.disabled(camera.info?.live != true).accessibilityLabel("相机取景画面")
            }
            if let busy {
                Text(busy).font(.headline.monospacedDigit()).padding(10).background(.black.opacity(0.65),in:Capsule())
            }
        }.overlay(alignment:.bottomLeading) {
            if histogram,let frame = camera.frame {
                Histogram(image:frame).padding(6).allowsHitTesting(false)
            }
        }
    }
}

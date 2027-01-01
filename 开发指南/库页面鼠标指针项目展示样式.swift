import SwiftUI

struct ContentView4: View {
    @Environment(\.colorScheme) var colorScheme
    
    // 浅色模式：浅灰色；深色模式：白色
    var adaptiveBackground: Color     {
        colorScheme == .dark ? .white : Color(white: 0.9)
    }
    
    var body: some View {
        VStack {
            
            // 用户本地导入的项目
            // 在库页面的状态
            // 点击除按钮外的部分，会显示鼠标指针项目详情
            HStack(spacing: 20) {
                // 鼠标指针预览图
                Image("鼠标指针预览图")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 128)
                VStack(alignment: .leading, spacing: 8) {
                    // 鼠标指针名称
                    // 最多显示两行
                    Text("鼠标指针名称")
                        .font(.title)
                        .fontWeight(.bold)
                        .lineLimit(1)
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    // 作者名称
                    // 没有作者名称则显示为“来自导入”
                    Text("作者名称") 
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .fontWeight(.light)
                    
                    HStack(spacing: 10) {
                        
                        // “应用到系统”按钮
                        // 该鼠标指针项目，未应用到系统时展示此按钮
                        Button {
                            
                        } label: {
                            Text("应用")
                                .font(.headline)
                                .foregroundColor(.blue)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(adaptiveBackground))
                        }
                        // “恢复到系统”按钮，药丸形状按钮
                        // 该鼠标指针项目，已应用到系统时展示此按钮
                        Button {
                            
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.headline)
                                .foregroundColor(.blue)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(adaptiveBackground))
                        }
                        
                        // “更多”按钮，圆形按钮与左侧药丸按钮等高
                        // 此按钮仅在用户鼠标在该项目上 hover 时出现
                        Menu {
                            
                            Button {
                                
                            } label: {
                                Label("导出", systemImage: "square.and.arrow.up")
                            }
                            
                            Button {
                                
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.headline)
                                .fontWeight(.bold)
                                .foregroundColor(.blue)
                                .frame(width: 36, height: 36)
                                .background(Capsule().fill(adaptiveBackground))
                        }
                        
                    }
                    
                }
            }
            
            
        }
    }
}

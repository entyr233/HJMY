//
//  ReadingPreferencesView.swift
//  mtsk
//
//  阅读偏好设置页 - 从 MeTabView 拆分
//  注意：此组件已创建但尚未在 MeTabView 中集成
//

import SwiftUI

struct ReadingPreferencesView: View {
    @AppStorage("bs_autoAddOnRead") private var autoAddOnRead = false
    @AppStorage("changLiang") private var keepScreenOn = false
    
    var body: some View {
        Form {
            Section {
                Toggle("开始阅读自动加入书架", isOn: $autoAddOnRead)
            } footer: {
                Text("打开书籍阅读后自动添加到书架")
            }
            
            Section {
                Toggle("阅读时屏幕常亮", isOn: $keepScreenOn)
            } footer: {
                Text("阅读页面保持屏幕不自动熄灭")
            }
            
            Section {
                NavigationLink("词典规则") {
                    ReaderDictionaryRulesView()
                }
            } header: {
                Text("高级设置")
            } footer: {
                Text("更多外观、语音、内容过滤设置可在阅读页内工具栏中调整")
            }
        }
        .navigationTitle("阅读偏好")
        .navigationBarTitleDisplayMode(.inline)
    }
}

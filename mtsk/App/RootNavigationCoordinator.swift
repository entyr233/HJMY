import SwiftUI

@MainActor
final class RootNavigationCoordinator<Route: Hashable & Codable>: ObservableObject {
    @Published private(set) var resetRevision = 0

    @Published var path: [Route] = [] {
        didSet {
            if route != path.last {
                route = path.last
            }
        }
    }

    @Published var route: Route? {
        didSet {
            if let route {
                if path.last != route {
                    path.append(route)
                }
            } else {
                if !path.isEmpty {
                    path.removeAll()
                }
            }
        }
    }

    func present(_ route: Route) {
        resetRevision &+= 1
        if #available(iOS 16.4, *) {
            // 16.4+ 走 navigationDestination(isPresented:) 兼容包装，机制正常。
            self.path = [route]
            self.route = route
            return
        }
        // iOS 16.0–16.3：根栈用 NavigationStack(path:) 驱动。若上一次路由被系统手势
        // 回退而 path 绑定未同步（或用户在栈异常状态下重复点击入口），同值赋值是
        // no-op，表现为"点搜索/设置没反应，大退 App 才能进"。
        // 先清空再在下一轮 runloop 重新置位，强制栈重新走一次 push。
        if path.last == route {
            path = []
            self.route = nil
            Task { @MainActor [weak self] in
                self?.path = [route]
                self?.route = route
            }
            return
        }
        self.path = [route]
        self.route = route
    }

    func push(_ route: Route) {
        self.path.append(route)
        self.route = route
    }

    func pop() {
        if !path.isEmpty {
            path.removeLast()
        }
        self.route = path.last
    }

    func popToRoot() {
        resetPath()
    }

    func dismissPresentedRoute() {
        pop()
    }

    func resetPath() {
        resetRevision &+= 1
        path.removeAll()
        route = nil
    }

    func restorePath(from snapshot: String) {
        guard !snapshot.isEmpty,
              let data = snapshot.data(using: .utf8)
        else {
            return
        }
        if let decodedPath = try? JSONDecoder().decode([Route].self, from: data), !decodedPath.isEmpty {
            self.path = decodedPath
            self.route = decodedPath.last
            return
        }
        if let singleRoute = try? JSONDecoder().decode(Route.self, from: data) {
            self.path = [singleRoute]
            self.route = singleRoute
        }
    }

    func encodedPathSnapshot() -> String {
        let routesToEncode = !path.isEmpty ? path : (route.map { [$0] } ?? [])
        guard !routesToEncode.isEmpty,
              let data = try? JSONEncoder().encode(routesToEncode),
              let snapshot = String(data: data, encoding: .utf8)
        else {
            return ""
        }
        return snapshot
    }
}

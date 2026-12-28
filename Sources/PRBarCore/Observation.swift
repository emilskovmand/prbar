#if !canImport(Combine)
// Combine only exists on Apple's platforms. These stand-ins let `Store` compile without it; nothing
// observes single properties there, and `Store.onChange` reports every change.

package protocol ObservableObject: AnyObject {}

package struct ObjectWillChange {
    package func send() {}
}

extension ObservableObject {
    package var objectWillChange: ObjectWillChange { ObjectWillChange() }
}

@propertyWrapper
package struct Published<Value> {
    package var wrappedValue: Value

    package init(wrappedValue: Value) {
        self.wrappedValue = wrappedValue
    }
}
#endif

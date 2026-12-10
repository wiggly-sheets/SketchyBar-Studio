import Foundation
@testable import SketchyBarStudio
import XCTest

/// The tests of the reader of the replies of the daemon.
final class LiveBarQueryReaderTests: XCTestCase {

    // MARK: - The query of the daemon

    /// The reader of the reply of a query takes the values of the item.
    func testTheQueryReaderReadsTheValuesOfAnItem() {
        let reply = """
        {
        	"name": "clock",
        	"type": "item",
        	"geometry": {
        		"drawing": "on",
        		"position": "right",
        		"background": {
        			"color": "0xff000000"
        		}
        	},
        	"icon": {
        		"value": "SF:Clock",
        		"color": "0xffffffff"
        	},
        	"label": {
        		"value": "10:00",
        		"color": "0xff00ff00"
        	},
        	"scripting": {
        		"script": "sketchybar --set clock label=12:00",
        		"update_freq": 5,
        		"updates": "on"
        	},
        	"bounding_rects": {
        		"display-1": {
        			"origin": [ 0.000000, 0.000000 ],
        			"size": [ 100.000000, 25.000000 ]
        		}
        	}
        }
        """

        let values = LiveBarQuery.values(in: reply)
        XCTAssertEqual(values["name"], "clock")
        XCTAssertEqual(values["label.value"], "10:00")
        XCTAssertEqual(values["label.color"], "0xff00ff00")
        XCTAssertEqual(values["icon.value"], "SF:Clock")
        XCTAssertEqual(values["geometry.position"], "right")
        XCTAssertEqual(values["geometry.background.color"], "0xff000000")
        XCTAssertEqual(values["scripting.updates"], "on")
        XCTAssertEqual(values["scripting.update_freq"], "5")
    }

    /// The daemon does not escape the backslash of a value, so a value
    /// with a backslash in it cannot be read back with certainty and is
    /// left out.
    func testTheQueryReaderLeavesOutAValueWithABackslash() {
        let reply = "{ \"label\": { \"value\": \"C:\\Users\" } }"
        let values = LiveBarQuery.values(in: reply)
        XCTAssertNil(values["label.value"])
    }

    /// A quote inside a value cuts the value short, so the value is not
    /// readable and the rest of the reply still is.
    func testTheQueryReaderLeavesOutAValueWithAQuoteInIt() {
        let reply = "{ \"label\": { \"value\": \"He said \"hi\"\" }, \"icon\": { \"value\": \"SF:Clock\" } }"
        let values = LiveBarQuery.values(in: reply)
        XCTAssertNil(values["label.value"])
        XCTAssertEqual(values["icon.value"], "SF:Clock")
    }

    /// A quote in a value followed by a comma breaks the reply: the
    /// reader would read the value short and the rest of the reply wrong.
    ///
    /// Such a reply is refused as a whole, so the value that was cut
    /// short is never stored and a Restore never writes it back.
    func testTheQueryReaderRefusesAValueWithARawQuoteInIt() {
        let reply = "{ \"label\": { \"value\": \"He said \", hi\" }, \"icon\": { \"value\": \"SF:Clock\" } }"
        let values = LiveBarQuery.values(in: reply)
        XCTAssertNil(values["label.value"])
        XCTAssertNil(values["icon.value"])
    }

    /// A newline in a value is a newline of the value, so the reader keeps
    /// it and reads the rest of the reply.
    func testTheQueryReaderKeepsANewlineInAValue() {
        let reply = "{ \"label\": { \"value\": \"one\ntwo\" }, \"icon\": { \"value\": \"SF:Clock\" } }"
        let values = LiveBarQuery.values(in: reply)
        XCTAssertEqual(values["label.value"], "one\ntwo")
        XCTAssertEqual(values["icon.value"], "SF:Clock")
    }

    /// A reply that ends in the middle is not read as a whole, so the
    /// value that was cut is left out.
    func testTheQueryReaderLeavesOutTheValueOfATruncatedReply() {
        let reply = "{ \"label\": { \"value\": \"10:00\""
        let values = LiveBarQuery.values(in: reply)
        XCTAssertNil(values["label.value"])
    }

    /// A value that ends with a backslash cannot be read back, so it is
    /// left out.
    func testTheQueryReaderLeavesOutAValueWithATrailingBackslash() {
        let reply = "{ \"label\": { \"value\": \"C:\\\" } }"
        let values = LiveBarQuery.values(in: reply)
        XCTAssertNil(values["label.value"])
    }

    /// The refusal of the daemon is found in its answer.
    ///
    /// The refusal always starts the answer of the daemon, so an answer
    /// that only holds `[!]` in a value is not a refusal.
    func testTheRefusalOfTheDaemonIsFound() {
        let output = "[!] Set: Item not found 'clock'\n"
        XCTAssertEqual(LiveBarCommandResult.failure(in: output),
                       "Set: Item not found 'clock'")
        XCTAssertNil(LiveBarCommandResult.failure(in: "{ \"name\": \"clock\" }"))
        XCTAssertNil(LiveBarCommandResult.failure(in: "{ \"label\": { \"value\": \"[!] hello\" } }"))
    }
}

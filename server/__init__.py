"""Reconstruct a signed-in owner's accepted Records project for the Files reader."""


def read_native_project(db, names, item, ordinal):
    model, = db.execute('SELECT webos_records.open_native(%s,%s,%s)', (names, item, ordinal)).fetchone()
    return model

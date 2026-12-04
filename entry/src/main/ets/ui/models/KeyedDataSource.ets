@Observed
export class DataRow<T> {
  readonly key: string;
  value: T;

  constructor(key: string, value: T) {
    this.key = key;
    this.value = value;
  }
}

export class KeyedDataSource<T> implements IDataSource {
  private readonly rows: DataRow<T>[] = [];
  private readonly listeners: DataChangeListener[] = [];
  private readonly key: (row: T) => string;
  private readonly same: (left: T, right: T) => boolean;

  constructor(key: (row: T) => string, same?: (left: T, right: T) => boolean) {
    this.key = key;
    this.same = same ?? ((left: T, right: T) => left === right);
  }

  totalCount(): number {
    return this.rows.length;
  }

  getData(index: number): DataRow<T> {
    return this.rows[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  replace(next: T[]): void {
    const listeners = this.listeners.slice();
    const nextKeys = new Set(next.map(this.key));
    for (let index = this.rows.length - 1; index >= 0; index--) {
      if (!nextKeys.has(this.rows[index].key)) {
        this.rows.splice(index, 1);
        listeners.forEach(listener => listener.onDataDelete(index));
      }
    }
    const retained = new Set(this.rows.map(row => row.key));
    next.forEach((row, index) => {
      const key = this.key(row);
      if (!retained.has(key)) {
        this.rows.splice(index, 0, new DataRow<T>(key, row));
        listeners.forEach(listener => listener.onDataAdd(index));
        return;
      }
      if (this.rows[index].key !== key) {
        const from = this.rows.findIndex(item => item.key === key);
        const previous = this.rows[index];
        this.rows[index] = this.rows[from];
        this.rows[from] = previous;
        listeners.forEach(listener => listener.onDataMove(from, index));
      }
      if (!this.same(this.rows[index].value, row)) {
        // ArkUI observes the value through @ObjectLink even while the component key stays the same.
        this.rows[index].value = row;
        listeners.forEach(listener => listener.onDataChange(index));
      }
    });
  }
}
